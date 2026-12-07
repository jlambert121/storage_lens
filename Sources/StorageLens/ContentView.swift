import AppKit
import StorageLensCore
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 250)
        } detail: {
            DetailView()
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { state.goUp() } label: {
                    Label("Enclosing Folder", systemImage: "chevron.up")
                }
                .disabled(!state.canGoUp)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { state.chooseFolder() } label: {
                    Label("Choose Folder", systemImage: "folder.badge.plus")
                }
                Button { state.rescanSelected() } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .disabled(state.selectedRecord == nil)
            }
        }
        .confirmationDialog(
            "Move “\(state.pendingTrash?.name ?? "")” to the Trash?",
            isPresented: Binding(get: { state.pendingTrash != nil }, set: { if !$0 { state.pendingTrash = nil } }),
            presenting: state.pendingTrash
        ) { node in
            Button("Move to Trash", role: .destructive) { state.trash(node) }
            Button("Cancel", role: .cancel) {}
        } message: { node in
            Text("\(node.path)\n\(formatBytes(node.size))")
        }
        .alert(
            "The item couldn’t be moved to the Trash.",
            isPresented: Binding(get: { state.alertMessage != nil }, set: { if !$0 { state.alertMessage = nil } }),
            presenting: state.alertMessage
        ) { _ in
            Button("OK") {}
        } message: { message in
            Text(message)
        }
    }
}

struct SidebarView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var state = state
        List(selection: $state.selectedRecordID) {
            Section("Volumes") {
                ForEach(state.volumes) { volume in
                    Button { state.open(path: volume.url.path) } label: {
                        VolumeRow(volume: volume)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !state.records.isEmpty {
                Section("Analyses") {
                    ForEach(state.records) { record in
                        RecordRow(record: record)
                            .tag(record.id)
                            .contextMenu {
                                Button("Rescan") { state.rescan(record) }
                                Button("Reveal in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: record.path)])
                                }
                                Divider()
                                Button("Remove from List") { state.remove(record) }
                            }
                    }
                }
            }
        }
        .onAppear { state.refreshVolumes() }
    }
}

struct VolumeRow: View {
    let volume: Volume

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(volume.name, systemImage: "internaldrive")
            ProgressView(value: Double(volume.totalCapacity - volume.availableCapacity), total: Double(max(volume.totalCapacity, 1)))
                .controlSize(.small)
            Text("\(formatBytes(volume.availableCapacity)) free of \(formatBytes(volume.totalCapacity))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

struct RecordRow: View {
    let record: ScanRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(record.displayName, systemImage: "chart.pie")
                .lineLimit(1)
            Group {
                switch record.phase {
                case .scanning: Text("Scanning…")
                case .cancelled: Text("Cancelled")
                case .finished: Text(record.root.map { formatBytes($0.size) } ?? "")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .help(record.path)
    }
}

struct DetailView: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let record = state.selectedRecord {
            switch record.phase {
            case .scanning:
                ScanningView(record: record)
            case .cancelled:
                ContentUnavailableView {
                    Label("Scan Cancelled", systemImage: "xmark.circle")
                } description: {
                    Text(record.path)
                } actions: {
                    Button("Scan Again") { state.rescan(record) }
                }
            case .finished:
                if let root = record.root, let focus = record.focus {
                    ResultsView(record: record, root: root, focus: focus)
                }
            }
        } else {
            ContentUnavailableView {
                Label("Analyze a Disk or Folder", systemImage: "internaldrive")
            } description: {
                Text("Pick a volume in the sidebar or choose any folder. Results stay in memory until you quit or rescan.")
            } actions: {
                Button("Choose Folder…") { state.chooseFolder() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

struct ScanningView: View {
    @Environment(AppState.self) private var state
    let record: ScanRecord

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            let progress = record.progress
            let elapsed = Duration.seconds(max(context.date.timeIntervalSince(record.startedAt), 0))
            VStack(spacing: 14) {
                ProgressView()
                    .controlSize(.large)
                Text("Analyzing \(record.path)")
                    .font(.title3)
                Text("\(progress.filesScanned.formatted()) files · \(formatBytes(progress.bytesScanned)) · \(elapsed.formatted(.time(pattern: .minuteSecond)))")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(progress.currentPath)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 520)
                Button("Cancel") { state.cancel(record) }
            }
            .padding()
        }
    }
}

struct ResultsView: View {
    @Environment(AppState.self) private var state
    let record: ScanRecord
    let root: FileNode
    let focus: FileNode

    var body: some View {
        let revision = state.revision
        VStack(spacing: 0) {
            BreadcrumbBar(focus: focus)
            Divider()
            if record.unreadableCount > 0 {
                AccessBanner(count: record.unreadableCount)
                Divider()
            }
            HSplitView {
                SunburstView(record: record, focus: focus, revision: revision)
                    .padding(16)
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                ItemTable(record: record, focus: focus, revision: revision)
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            StatusBar(record: record, focus: focus)
        }
        .navigationTitle(record.displayName)
        .navigationSubtitle("\(formatBytes(root.size)) · \(root.fileCount.formatted()) files")
    }
}

struct BreadcrumbBar: View {
    @Environment(AppState.self) private var state
    let focus: FileNode

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(focus.lineage.enumerated()), id: \.offset) { index, node in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Button(node.displayName) { state.focus(on: node) }
                        .buttonStyle(.borderless)
                        .fontWeight(node === focus ? .semibold : .regular)
                        .foregroundStyle(node === focus ? .primary : .secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }
}

struct AccessBanner: View {
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(.orange)
            Text("\(count.formatted()) items couldn’t be read. Grant Storage Lens Full Disk Access to include them, then rescan.")
                .font(.callout)
            Spacer()
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12))
    }
}

struct StatusBar: View {
    @Environment(AppState.self) private var state
    let record: ScanRecord
    let focus: FileNode

    var body: some View {
        let node = state.hovered ?? record.selection ?? focus
        HStack(spacing: 12) {
            Text(node.path)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if let scan = state.subfolderScan {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Rescanning \((scan.path as NSString).lastPathComponent): \(scan.progress.filesScanned.formatted()) files")
                    }
                }
            } else {
                Text("Scanned \(record.startedAt.formatted(date: .omitted, time: .shortened)) in \(Duration.seconds(record.duration).formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))")
                    .foregroundStyle(.secondary)
            }
            Text(node.isDirectory ? "\(formatBytes(node.size)) · \(node.fileCount.formatted()) files" : formatBytes(node.size))
                .monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

struct ItemMenu: View {
    @Environment(AppState.self) private var state
    let node: FileNode

    var body: some View {
        if node.isDirectory {
            Button("Open") { state.focus(on: node) }
        }
        Button("Reveal in Finder") { state.reveal(node) }
        if node.isDirectory {
            Button("Rescan Folder") { state.rescan(subfolder: node) }
                .disabled(state.subfolderScan != nil)
        }
        Divider()
        Button("Move to Trash…", role: .destructive) { state.requestTrash(node) }
            .disabled(node.parent == nil)
    }
}
