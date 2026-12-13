import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var store: WorkspaceStore?
    private var idlePolicy = IdleLockPolicy()
    private var timer: Timer?
    private var eventMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    func attach(_ store: WorkspaceStore) {
        guard self.store == nil else { return }
        self.store = store
        Task { await store.refreshCloudVault(preferExistingVault: true) }
        observers.append(NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak store] _ in
            Task { @MainActor in await store?.iCloudAccountChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak store] _ in
            Task { @MainActor in await store?.refreshCloudVault() }
        })
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            self?.idlePolicy.recordActivity()
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let store = self.store, !store.isLocked, !store.isBusy,
                      self.idlePolicy.shouldLock(minutes: store.autoLockMinutes) else { return }
                self.idlePolicy.recordActivity()
                await store.lockVault()
            }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.screensDidSleepNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let store = self?.store, !store.isLocked || store.isBusy else { return }
                    await store.lockVault()
                }
            })
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        Task { sender.reply(toApplicationShouldTerminate: await store.prepareForTermination()) }
        return .terminateLater
    }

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
    @State private var store = WorkspaceStore(recoveryRoot: DraftJournal.defaultRoot)

    var body: some Scene {
        Window("Qmacs Editor", id: "main") {
            ContentView(store: store)
                .onAppear { appDelegate.attach(store) }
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
