import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct QMacsEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = WorkspaceStore()

    var body: some Scene {
        WindowGroup("Q-Macs Editor", id: "main") {
            ContentView(store: store)
                .frame(minWidth: 1120, minHeight: 720)
                .preferredColorScheme(store.selectedTheme.preferredColorScheme)
        }
        .commands {
            QMacsCommands(store: store)
        }

        Settings {
            SettingsView(store: store)
        }
    }
}
