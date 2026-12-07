import Foundation

public final class FileNode: Identifiable, @unchecked Sendable {
    public private(set) var name: String
    public let isDirectory: Bool
    public let isReadable: Bool
    public private(set) var size: Int64
    public private(set) var fileCount: Int
    public private(set) var children: [FileNode] = []
    public private(set) weak var parent: FileNode?

    init(name: String, isDirectory: Bool, size: Int64, fileCount: Int, isReadable: Bool = true) {
        self.name = name
        self.isDirectory = isDirectory
        self.size = size
        self.fileCount = fileCount
        self.isReadable = isReadable
    }

    public var id: ObjectIdentifier { ObjectIdentifier(self) }

    public var path: String {
        guard let parent else { return name }
        let base = parent.path
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: isDirectory) }

    public var displayName: String {
        guard parent == nil, name != "/" else { return name }
        return (name as NSString).lastPathComponent
    }

    public var lineage: [FileNode] {
        var nodes: [FileNode] = []
        var current: FileNode? = self
        while let node = current {
            nodes.append(node)
            current = node.parent
        }
        return nodes.reversed()
    }

    public func isWithin(_ ancestor: FileNode) -> Bool {
        var current: FileNode? = self
        while let node = current {
            if node === ancestor { return true }
            current = node.parent
        }
        return false
    }

    func adopt(_ nodes: [FileNode]) {
        for node in nodes {
            node.parent = self
            size += node.size
            fileCount += node.fileCount
        }
        children.append(contentsOf: nodes)
        children.sort { $0.size > $1.size }
    }

    public func detach() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        self.parent = nil
        parent.propagate(sizeDelta: -size, countDelta: -fileCount)
    }

    public func replace(with replacement: FileNode) {
        replacement.name = name
        guard let parent, let index = parent.children.firstIndex(where: { $0 === self }) else { return }
        parent.children[index] = replacement
        replacement.parent = parent
        self.parent = nil
        parent.propagate(sizeDelta: replacement.size - size, countDelta: replacement.fileCount - fileCount)
    }

    private func propagate(sizeDelta: Int64, countDelta: Int) {
        var current: FileNode? = self
        while let node = current {
            node.size += sizeDelta
            node.fileCount += countDelta
            node.children.sort { $0.size > $1.size }
            current = node.parent
        }
    }
}
