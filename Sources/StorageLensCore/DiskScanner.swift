import Darwin
import Foundation
import Synchronization

public final class ScanProgress: Sendable {
    private let files = Atomic<Int>(0)
    private let bytes = Atomic<Int64>(0)
    private let unreadable = Atomic<Int>(0)
    private let current = Mutex<String>("")

    public init() {}

    public var filesScanned: Int { files.load(ordering: .relaxed) }
    public var bytesScanned: Int64 { bytes.load(ordering: .relaxed) }
    public var unreadableCount: Int { unreadable.load(ordering: .relaxed) }
    public var currentPath: String { current.withLock { $0 } }

    func record(files count: Int, bytes size: Int64) {
        files.wrappingAdd(count, ordering: .relaxed)
        bytes.wrappingAdd(size, ordering: .relaxed)
    }

    func recordUnreadable() {
        unreadable.wrappingAdd(1, ordering: .relaxed)
    }

    func enter(_ path: String) {
        current.withLock { $0 = path }
    }
}

public enum DiskScanner {
    @concurrent
    public static func scan(path: String, progress: ScanProgress) async -> FileNode {
        let root = normalizedPath(path)
        var excluded = mountPoints()
        excluded.remove(root)
        let walker = Walker(progress: progress, excluded: excluded, hardLinks: HardLinkRegistry())
        return await walker.scanRoot(root)
    }

    public static func normalizedPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func mountPoints() -> Set<String> {
        var buffer: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&buffer, MNT_NOWAIT)
        guard count > 0, let buffer else { return [] }
        return Set((0..<Int(count)).map { index in
            withUnsafeBytes(of: buffer[index].f_mntonname) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
        })
    }
}

final class HardLinkRegistry: Sendable {
    private struct Key: Hashable {
        let device: Int32
        let inode: UInt64
    }

    private let seen = Mutex<Set<Key>>([])

    func claim(device: dev_t, inode: ino_t) -> Bool {
        seen.withLock { $0.insert(Key(device: device, inode: inode)).inserted }
    }
}

private struct Subdirectory: Sendable {
    let name: String
    let info: stat
}

private struct Listing {
    var files: [FileNode] = []
    var directories: [Subdirectory] = []
}

private extension stat {
    var isDirectory: Bool { (st_mode & S_IFMT) == S_IFDIR }
    var allocatedSize: Int64 { Int64(st_blocks) * 512 }
}

struct Walker: Sendable {
    static let parallelDepth = 6
    private static let nameOffset = MemoryLayout<dirent>.offset(of: \.d_name)!

    let progress: ScanProgress
    let excluded: Set<String>
    let hardLinks: HardLinkRegistry

    func scanRoot(_ path: String) async -> FileNode {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            progress.recordUnreadable()
            return FileNode(name: path, isDirectory: true, size: 0, fileCount: 0, isReadable: false)
        }
        guard info.isDirectory else {
            let node = file(named: path, info: info)
            progress.record(files: 1, bytes: node.size)
            return node
        }
        return await directory(at: path, name: path, info: info, depth: 0)
    }

    private func directory(at path: String, name: String, info: stat, depth: Int) async -> FileNode {
        guard let listing = list(path) else { return unreadable(name, info) }
        let subdirectories = await withTaskGroup(of: FileNode.self, returning: [FileNode].self) { group in
            for sub in listing.directories {
                let childPath = Self.join(path, sub.name)
                group.addTask {
                    if depth + 1 < Self.parallelDepth {
                        await directory(at: childPath, name: sub.name, info: sub.info, depth: depth + 1)
                    } else {
                        directorySync(at: childPath, name: sub.name, info: sub.info)
                    }
                }
            }
            var results: [FileNode] = []
            for await child in group { results.append(child) }
            return results
        }
        let node = FileNode(name: name, isDirectory: true, size: info.allocatedSize, fileCount: 0)
        node.adopt(listing.files + subdirectories)
        return node
    }

    private func directorySync(at path: String, name: String, info: stat) -> FileNode {
        guard let listing = list(path) else { return unreadable(name, info) }
        var children = listing.files
        children.reserveCapacity(children.count + listing.directories.count)
        for sub in listing.directories {
            children.append(directorySync(at: Self.join(path, sub.name), name: sub.name, info: sub.info))
        }
        let node = FileNode(name: name, isDirectory: true, size: info.allocatedSize, fileCount: 0)
        node.adopt(children)
        return node
    }

    private func list(_ path: String) -> Listing? {
        guard !Task.isCancelled else { return Listing() }
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            progress.recordUnreadable()
            return nil
        }
        guard let stream = fdopendir(descriptor) else {
            close(descriptor)
            progress.recordUnreadable()
            return nil
        }
        defer { closedir(stream) }
        progress.enter(path)

        var listing = Listing()
        var bytes: Int64 = 0
        while let entry = readdir(stream) {
            let cName = UnsafeRawPointer(entry).advanced(by: Self.nameOffset).assumingMemoryBound(to: CChar.self)
            if Self.isDotEntry(cName) { continue }
            var info = stat()
            guard fstatat(descriptor, cName, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                progress.recordUnreadable()
                continue
            }
            let name = String(cString: cName)
            if info.isDirectory {
                if excluded.contains(Self.join(path, name)) { continue }
                bytes += info.allocatedSize
                listing.directories.append(Subdirectory(name: name, info: info))
            } else {
                let node = file(named: name, info: info)
                bytes += node.size
                listing.files.append(node)
            }
        }
        progress.record(files: listing.files.count, bytes: bytes)
        return listing
    }

    private func file(named name: String, info: stat) -> FileNode {
        let isDuplicateLink = info.st_nlink > 1 && !hardLinks.claim(device: info.st_dev, inode: info.st_ino)
        return FileNode(name: name, isDirectory: false, size: isDuplicateLink ? 0 : info.allocatedSize, fileCount: 1)
    }

    private func unreadable(_ name: String, _ info: stat) -> FileNode {
        FileNode(name: name, isDirectory: true, size: info.allocatedSize, fileCount: 0, isReadable: false)
    }

    private static func isDotEntry(_ name: UnsafePointer<CChar>) -> Bool {
        name[0] == 0x2E && (name[1] == 0 || (name[1] == 0x2E && name[2] == 0))
    }

    static func join(_ path: String, _ name: String) -> String {
        path.hasSuffix("/") ? path + name : path + "/" + name
    }
}
