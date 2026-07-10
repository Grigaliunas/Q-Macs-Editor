import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Reopen the main window when the user clicks the Dock icon and no window is visible.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(self)
                break
            }
        }
        return true
    }
}

@main
struct QMacsEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = WorkspaceStore()

    var body: some Scene {
        Window("Qmacs Editor", id: "main") {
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
