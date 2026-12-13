import Foundation
import XCTest
@testable import QMacsEditor

@MainActor
final class CloudVaultWorkspaceTests: XCTestCase {
    private let password = "Synthetic7!VaultPhrase#2026"
    private var root: URL!
    private var defaults: UserDefaults!
    private var settings: ConfigurationService!
    private var documents: URL { root.appendingPathComponent("Cloud/Documents", isDirectory: true) }

    override func setUp() async throws {
        let suite = "qmacs-cloud-workspace-" + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        root = directory
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        settings = ConfigurationService(directory: root.appendingPathComponent("Settings"),
                                        legacyVaultDirectory: root.appendingPathComponent("OldVault"))
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func resolver(inventory: @escaping @Sendable (URL) async throws -> Bool = { _ in false }) -> MacCloudVaultResolver {
        let directory = documents
        return MacCloudVaultResolver(cloudFolder: { .init(directory: directory, identity: "test-account") },
                                     networkAvailable: { true }, cloudInventory: inventory)
    }

    private func workspace(_ cloud: MacCloudVaultResolver) -> WorkspaceStore {
        WorkspaceStore(configurationService: settings, legacyDefaults: defaults, cloudResolver: cloud)
    }

    func testFreshMacOpensExistingSharedVaultAndSavesBackToSameFile() async throws {
        let service = FileVaultService()
        let note = EditorBuffer(title: "From iPhone", body: "Original text", location: .vault)
        try service.save(buffers: [note], password: password, directory: documents)
        let store = workspace(resolver())
        XCTAssertFalse(store.canCreateVault)
        await store.refreshCloudVault(preferExistingVault: true)
        XCTAssertTrue(store.isVaultPlaceholderSelected)
        XCTAssertEqual(store.vaultDirectoryURL, documents)
        XCTAssertTrue(store.isLocked)
        store.masterPassword = password
        await store.unlockVault()
        XCTAssertEqual(store.selectedBuffer?.id, note.id)
        store.updateSelectedBody("Edited on Mac")
        await store.saveVaultChanges()
        XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: documents).buffers.first?.body, "Edited on Mac")
    }

    func testCreationRechecksICloudAfterAnotherDeviceCreatesTheVault() async throws {
        let store = workspace(resolver())
        await store.refreshCloudVault()
        XCTAssertTrue(store.canCreateVault)
        let service = FileVaultService()
        let note = EditorBuffer(title: "Remote note", body: "Keep me", location: .vault)
        try service.save(buffers: [note], password: password, directory: documents)
        let file = service.vaultURL(in: documents)
        let before = try Data(contentsOf: file)
        store.masterPassword = password
        store.selectedMFAMethod = .none
        await store.createVaultAsync()
        XCTAssertTrue(store.isLocked)
        XCTAssertTrue(store.canUnlockVault)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testDownloadedVaultOpensWithoutHavingToChooseTheFolderAgain() async throws {
        let store = workspace(resolver { _ in true })
        let discovery = Task { await store.refreshCloudVault(preferExistingVault: true) }
        let timeout = ContinuousClock.now.advanced(by: .seconds(5))
        while !store.vaultFileStatus.hasPrefix("Downloading") && ContinuousClock.now < timeout {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(store.vaultFileStatus.hasPrefix("Downloading"))
        XCTAssertFalse(store.canCreateVault)
        try FileVaultService().save(buffers: [], password: password, directory: documents)
        await discovery.value
        XCTAssertTrue(store.canUnlockVault)
        XCTAssertTrue(store.isVaultPlaceholderSelected)
    }

    func testUnavailableCloudAllowsManualSelectionRelaunchAndReturnToDefault() async throws {
        let unavailable = MacCloudVaultResolver(cloudFolder: { throw CloudVaultAccessError.unavailable })
        let store = workspace(unavailable)
        await store.refreshCloudVault()
        XCTAssertNil(store.vaultDirectoryURL)
        XCTAssertFalse(store.canUnlockVault)
        XCTAssertFalse(store.canCreateVault)
        let manual = root.appendingPathComponent("Selected", isDirectory: true)
        try FileManager.default.createDirectory(at: manual, withIntermediateDirectories: true)
        await store.changeVaultLocation(to: manual)
        XCTAssertEqual(store.vaultDirectoryURL?.path, manual.path)
        store.masterPassword = password
        store.selectedMFAMethod = .none
        await store.createVaultAsync()
        XCTAssertFalse(store.isLocked)
        await store.lockVault()
        let relaunched = workspace(resolver())
        XCTAssertFalse(relaunched.usesICloudVault)
        XCTAssertEqual(relaunched.vaultDirectoryURL?.resolvingSymlinksInPath(), manual.resolvingSymlinksInPath())
        XCTAssertTrue(relaunched.canUnlockVault)
        await relaunched.changeVaultLocation(to: nil)
        XCTAssertTrue(relaunched.usesICloudVault)
        XCTAssertTrue(relaunched.canCreateVault)
        XCTAssertTrue(FileVaultService().exists(in: manual))
        XCTAssertFalse(FileVaultService().exists(in: documents))
        let final = workspace(resolver())
        await final.refreshCloudVault()
        XCTAssertEqual(final.vaultDirectoryURL, documents)
    }

    func testCloudLookupFinishingAfterFolderChoiceCannotRedirectWrites() async throws {
        let gate = InventoryGate()
        let store = workspace(resolver { _ in await gate.check() })
        let lookup = Task { await store.refreshCloudVault() }
        await gate.waitUntilStarted()
        let manual = root.appendingPathComponent("Manual", isDirectory: true)
        try FileManager.default.createDirectory(at: manual, withIntermediateDirectories: true)
        await store.changeVaultLocation(to: manual)
        await gate.finish()
        await lookup.value
        XCTAssertFalse(store.usesICloudVault)
        XCTAssertEqual(store.vaultDirectoryURL?.path, manual.path)
        XCTAssertTrue(store.canCreateVault)
    }
}

private actor InventoryGate {
    private var completion: CheckedContinuation<Bool, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func check() async -> Bool {
        await withCheckedContinuation { continuation in
            completion = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if completion != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func finish() {
        completion?.resume(returning: false)
        completion = nil
    }
}
