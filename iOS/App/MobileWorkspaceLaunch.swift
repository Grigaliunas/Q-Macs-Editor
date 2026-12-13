import Foundation

@MainActor
func makeMobileWorkspace() -> MobileWorkspace {
    #if DEBUG && targetEnvironment(simulator)
    if let value = ProcessInfo.processInfo.environment["QMACS_TEST_WORKSPACE"],
       let id = UUID(uuidString: value),
       let defaults = UserDefaults(suiteName: "qmacs.ui-tests." + id.uuidString) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        let storage = MobileVaultStorage(defaults: defaults, networkAvailable: { true }, cloudInventory: { _ in false }, cloudFolder: {
            MobileVaultStorage.CloudFolder(directory: directory.appendingPathComponent("Cloud"), identity: id.uuidString)
        })
        return MobileWorkspace(storage: storage, journal: WorkspaceJournal(directory: directory.appendingPathComponent("Recovery")))
    }
    #endif
    return MobileWorkspace()
}
