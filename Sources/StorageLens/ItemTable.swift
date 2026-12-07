import StorageLensCore
import SwiftUI

struct ItemTable: View {
    @Environment(AppState.self) private var state
    let record: ScanRecord
    let focus: FileNode
    let revision: Int
    @State private var sortOrder = [KeyPathComparator(\FileNode.size, order: .reverse)]

    var body: some View {
        let rows = focus.children.sorted(using: sortOrder)
        let total = focus.size
        Table(rows, selection: selection(in: rows), sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { node in
                Label {
                    Text(node.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: Self.symbol(for: node))
                        .foregroundStyle(node.isDirectory ? Color.accentColor : .secondary)
                }
                .help(node.isReadable ? node.name : "\(node.name) couldn’t be read")
            }
            TableColumn("Size", value: \.size) { node in
                HStack(spacing: 8) {
                    SizeBar(fraction: Double(node.size) / Double(max(total, 1)))
                        .frame(width: 56, height: 6)
                    Text(formatBytes(node.size))
                        .monospacedDigit()
                }
            }
            .width(min: 130, ideal: 150)
            TableColumn("Share", value: \.size) { node in
                Text(formatPercent(node.size, of: total))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 50, ideal: 60)
            TableColumn("Files", value: \.fileCount) { node in
                Text(node.isDirectory ? node.fileCount.formatted() : "")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80)
        }
        .contextMenu(forSelectionType: FileNode.ID.self) { ids in
            if let node = rows.first(where: { ids.contains($0.id) }) {
                ItemMenu(node: node)
            }
        } primaryAction: { ids in
            guard let node = rows.first(where: { ids.contains($0.id) }) else { return }
            if node.isDirectory {
                state.focus(on: node)
            } else {
                state.reveal(node)
            }
        }
    }

    private func selection(in rows: [FileNode]) -> Binding<FileNode.ID?> {
        Binding(
            get: { record.selection?.id },
            set: { id in record.selection = rows.first { $0.id == id } }
        )
    }

    private static func symbol(for node: FileNode) -> String {
        if !node.isReadable { return "lock.fill" }
        return node.isDirectory ? "folder.fill" : "doc"
    }
}

struct SizeBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
    }
}
