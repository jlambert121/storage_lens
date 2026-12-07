import Foundation
import Testing
@testable import StorageLensCore

private func makeDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("StorageLensTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func write(_ byteCount: Int, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 7, count: byteCount).write(to: url)
}

private func duBytes(_ url: URL) throws -> Int64 {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/du")
    process.arguments = ["-sk", url.path]
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let kilobytes = Int64(output.split(whereSeparator: \.isWhitespace).first ?? "") ?? -1
    return kilobytes * 1024
}

@Suite struct ScannerTests {
    @Test func totalsMatchDu() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(150_000, to: root.appendingPathComponent("a/b/big.bin"))
        try write(10, to: root.appendingPathComponent("a/small.txt"))
        try write(9_000, to: root.appendingPathComponent("c/d/e/f/g/h/deep.bin"))

        let node = await DiskScanner.scan(path: root.path, progress: ScanProgress())

        #expect(node.fileCount == 3)
        #expect(node.size == (try duBytes(root)))
        #expect(node.children.map(\.name) == ["a", "c"])
        #expect(node.children[0].size >= node.children[1].size)
    }

    @Test func hardLinksCountedOnce() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("one/data.bin")
        try write(200_000, to: original)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("two"), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: original, to: root.appendingPathComponent("two/link.bin"))

        let node = await DiskScanner.scan(path: root.path, progress: ScanProgress())

        #expect(node.fileCount == 2)
        #expect(node.size == (try duBytes(root)))
        let fileSizes = node.children.flatMap(\.children).map(\.size).sorted()
        #expect(fileSizes[0] == 0)
        #expect(fileSizes[1] >= 200_000)
    }

    @Test func symlinksAreNotFollowed() async throws {
        let root = try makeDirectory()
        let outside = try makeDirectory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: outside)
        }
        try write(500_000, to: outside.appendingPathComponent("huge.bin"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("dirlink"), withDestinationURL: outside)

        let node = await DiskScanner.scan(path: root.path, progress: ScanProgress())

        #expect(node.size < 100_000)
        #expect(node.children.first?.isDirectory == false)
    }

    @Test func excludedMountOnSameDeviceIsSkipped() async throws {
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(100_000, to: root.appendingPathComponent("Users/me/file.bin"))
        try write(100_000, to: root.appendingPathComponent("Data/Users/me/file.bin"))
        let rootPath = DiskScanner.normalizedPath(root.path)
        let walker = Walker(progress: ScanProgress(), excluded: [rootPath + "/Data"], hardLinks: HardLinkRegistry())

        let node = await walker.scanRoot(rootPath)

        #expect(node.children.map(\.name) == ["Users"])
        #expect(node.fileCount == 1)
    }

    @Test func unreadableDirectoryIsReported() async throws {
        let root = try makeDirectory()
        let locked = root.appendingPathComponent("locked")
        try write(10, to: locked.appendingPathComponent("secret.txt"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }
        let progress = ScanProgress()

        let node = await DiskScanner.scan(path: root.path, progress: progress)

        #expect(progress.unreadableCount == 1)
        #expect(node.children.first?.isReadable == false)
    }
}

@Suite struct FileNodeTests {
    private func sampleTree() -> (root: FileNode, folder: FileNode, file: FileNode) {
        let root = FileNode(name: "/root", isDirectory: true, size: 0, fileCount: 0)
        let folder = FileNode(name: "folder", isDirectory: true, size: 0, fileCount: 0)
        let file = FileNode(name: "file", isDirectory: false, size: 300, fileCount: 1)
        let other = FileNode(name: "other", isDirectory: false, size: 200, fileCount: 1)
        folder.adopt([file])
        root.adopt([folder, other])
        return (root, folder, file)
    }

    @Test func pathsJoinFromRoot() {
        let tree = sampleTree()
        #expect(tree.file.path == "/root/folder/file")
        #expect(tree.file.lineage.map(\.name) == ["/root", "folder", "file"])
    }

    @Test func detachUpdatesAncestors() {
        let tree = sampleTree()
        tree.file.detach()
        #expect(tree.folder.size == 0)
        #expect(tree.root.size == 200)
        #expect(tree.root.fileCount == 1)
        #expect(tree.root.children.map(\.name) == ["other", "folder"])
        #expect(tree.file.parent == nil)
    }

    @Test func replaceKeepsNameAndUpdatesAncestors() {
        let tree = sampleTree()
        let fresh = FileNode(name: "/root/folder", isDirectory: true, size: 0, fileCount: 0)
        fresh.adopt([FileNode(name: "new", isDirectory: false, size: 50, fileCount: 1)])

        tree.folder.replace(with: fresh)

        #expect(fresh.name == "folder")
        #expect(fresh.parent === tree.root)
        #expect(tree.root.size == 250)
        #expect(tree.root.children.first === tree.root.children.first { $0.name == "other" })
        #expect(fresh.children[0].path == "/root/folder/new")
    }
}
