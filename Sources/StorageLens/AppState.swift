import AppKit
import Observation
import StorageLensCore

struct Volume: Identifiable, Hashable {
    let url: URL
    let name: String
    let totalCapacity: Int64
    let availableCapacity: Int64
    var id: URL { url }
}

struct SubfolderScan {
    let path: String
    let progress: ScanProgress
}

@MainActor @Observable
final class ScanRecord: Identifiable {
    enum Phase { case scanning, finished, cancelled }

    let id = UUID()
    let path: String
    var phase: Phase = .scanning
    var progress = ScanProgress()
    var root: FileNode?
    var focus: FileNode?
    var selection: FileNode?
    var startedAt = Date()
    var duration: TimeInterval = 0
    var unreadableCount = 0
    @ObservationIgnored var task: Task<Void, Never>?

    init(path: String) {
        self.path = path
    }

    var displayName: String { path == "/" ? "/" : (path as NSString).lastPathComponent }
}

@MainActor @Observable
final class AppState {
    private(set) var records: [ScanRecord] = []
    var selectedRecordID: ScanRecord.ID?
    var hovered: FileNode?
    var pendingTrash: FileNode?
    var alertMessage: String?
    private(set) var subfolderScan: SubfolderScan?
    private(set) var revision = 0
    private(set) var volumes: [Volume] = []

    init() {
        refreshVolumes()
    }

    var selectedRecord: ScanRecord? { records.first { $0.id == selectedRecordID } }

    var canGoUp: Bool { selectedRecord?.focus?.parent != nil }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Analyze"
        panel.message = "Choose a disk or folder to analyze"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(path: url.path)
    }

    func open(path: String) {
        let normalized = DiskScanner.normalizedPath(path)
        if let existing = records.first(where: { $0.path == normalized }) {
            selectedRecordID = existing.id
            return
        }
        let record = ScanRecord(path: normalized)
        records.append(record)
        selectedRecordID = record.id
        start(record)
    }

    func rescanSelected() {
        if let record = selectedRecord { rescan(record) }
    }

    func rescan(_ record: ScanRecord) {
        record.task?.cancel()
        let old = record.root
        record.root = nil
        record.focus = nil
        record.selection = nil
        hovered = nil
        pendingTrash = nil
        Self.release(old)
        start(record)
    }

    func cancel(_ record: ScanRecord) {
        record.task?.cancel()
    }

    func remove(_ record: ScanRecord) {
        record.task?.cancel()
        records.removeAll { $0 === record }
        if selectedRecordID == record.id { selectedRecordID = records.last?.id }
        let old = record.root
        record.root = nil
        record.focus = nil
        record.selection = nil
        hovered = nil
        Self.release(old)
    }

    func focus(on node: FileNode) {
        guard let record = selectedRecord else { return }
        if node.isDirectory {
            record.focus = node
            record.selection = nil
        } else {
            record.selection = node
        }
        hovered = nil
    }

    func goUp() {
        guard let record = selectedRecord, let current = record.focus, let parent = current.parent else { return }
        record.focus = parent
        record.selection = current
        hovered = nil
    }

    func reveal(_ node: FileNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func requestTrash(_ node: FileNode) {
        guard node.parent != nil else { return }
        pendingTrash = node
    }

    func trash(_ node: FileNode) {
        pendingTrash = nil
        guard let record = records.first(where: { $0.root.map(node.isWithin) ?? false }) else { return }
        do {
            try FileManager.default.trashItem(at: node.url, resultingItemURL: nil)
        } catch {
            alertMessage = error.localizedDescription
            return
        }
        if let focus = record.focus, focus.isWithin(node) { record.focus = node.parent }
        if let selection = record.selection, selection.isWithin(node) { record.selection = nil }
        hovered = nil
        node.detach()
        revision += 1
        refreshVolumes()
        Self.release(node)
    }

    func rescan(subfolder node: FileNode) {
        guard subfolderScan == nil, node.isDirectory,
              let record = records.first(where: { $0.root.map(node.isWithin) ?? false }),
              let root = record.root else { return }
        guard node !== root else {
            rescan(record)
            return
        }
        let progress = ScanProgress()
        let path = node.path
        subfolderScan = SubfolderScan(path: path, progress: progress)
        Task {
            let fresh = await DiskScanner.scan(path: path, progress: progress)
            subfolderScan = nil
            guard record.root === root, node.isWithin(root) else {
                Self.release(fresh)
                return
            }
            let focusInside = record.focus.map { $0.isWithin(node) } ?? false
            let selectionInside = record.selection.map { $0.isWithin(node) } ?? false
            node.replace(with: fresh)
            if focusInside { record.focus = fresh }
            if selectionInside { record.selection = record.selection === node ? fresh : nil }
            hovered = nil
            revision += 1
            Self.release(node)
        }
    }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [
            .volumeLocalizedNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        volumes = urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return Volume(
                url: url,
                name: values.volumeLocalizedName ?? url.lastPathComponent,
                totalCapacity: Int64(values.volumeTotalCapacity ?? 0),
                availableCapacity: values.volumeAvailableCapacityForImportantUsage ?? Int64(values.volumeAvailableCapacity ?? 0)
            )
        }
    }

    private func start(_ record: ScanRecord) {
        let progress = ScanProgress()
        let path = record.path
        record.progress = progress
        record.phase = .scanning
        record.startedAt = Date()
        record.unreadableCount = 0
        record.task = Task {
            let root = await DiskScanner.scan(path: path, progress: progress)
            guard record.progress === progress else {
                Self.release(root)
                return
            }
            guard !Task.isCancelled else {
                record.phase = .cancelled
                Self.release(root)
                return
            }
            record.root = root
            record.focus = root
            record.selection = nil
            record.unreadableCount = progress.unreadableCount
            record.duration = Date().timeIntervalSince(record.startedAt)
            record.phase = .finished
            revision += 1
            refreshVolumes()
        }
    }

    private nonisolated static func release(_ node: FileNode?) {
        guard let node else { return }
        Task.detached(priority: .background) { _ = node }
    }
}
