import AppKit
import SwiftUI

@main
struct StorageLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var state = AppState()

    var body: some Scene {
        Window("Storage Lens", id: "main") {
            ContentView()
                .environment(state)
                .frame(minWidth: 940, minHeight: 580)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Folder…") { state.chooseFolder() }
                    .keyboardShortcut("o")
                Button("Rescan") { state.rescanSelected() }
                    .keyboardShortcut("r")
                    .disabled(state.selectedRecord == nil)
            }
            CommandMenu("Go") {
                Button("Enclosing Folder") { state.goUp() }
                    .keyboardShortcut(.upArrow)
                    .disabled(!state.canGoUp)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func formatPercent(_ part: Int64, of whole: Int64) -> String {
    (Double(part) / Double(max(whole, 1))).formatted(.percent.precision(.fractionLength(1)))
}
