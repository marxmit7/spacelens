import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// One binary, two modes: the normal app, or an MCP server when run with --mcp.
@main
enum Entry {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--mcp") {
            MCPServer.run()
        }
        SpaceLensApp.main()
    }
}

struct SpaceLensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("SpaceLens") {
            RootView()
                .environmentObject(state)
                .frame(minWidth: 1080, minHeight: 700)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan") { state.scan() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(state.isScanning)
                Button("Choose Folder to Scan\u{2026}") { state.chooseFolder() }
                    .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}
