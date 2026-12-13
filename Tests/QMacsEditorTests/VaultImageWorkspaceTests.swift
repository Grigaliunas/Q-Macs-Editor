import Foundation
import XCTest
@testable import QMacsEditor

@MainActor
final class VaultImageWorkspaceTests: XCTestCase {
    private let password = "Synthetic7!VaultPhrase#2026"
    private let service = FileVaultService()

    private func workspace(inCloud: Bool = false) throws -> (store: WorkspaceStore, directory: URL) {
        let suite = "qmacs-image-workspace-\(UUID().uuidString)"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let directory = root.appendingPathComponent("vault", isDirectory: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let preferences = ConfigurationService(directory: root.appendingPathComponent("config"))
        var config = WorkspaceConfiguration()
        if !inCloud { config.vaultDirectory = directory.path }
        try preferences.save(config)
        let resolver = MacCloudVaultResolver(cloudFolder: { .init(directory: directory, identity: "test-account") },
                                             networkAvailable: { true }, cloudInventory: { _ in false })
        return (WorkspaceStore(configurationService: preferences, legacyDefaults: defaults, cloudResolver: resolver), directory)
    }

    func testLockedCloudImageDoesNotExposePrivatePolicyOrReuseEnteredCredentials() async throws {
        let (store, _) = try workspace(inCloud: true)
        await store.refreshCloudVault()
        store.masterPassword = password
        store.selectedMFAMethod = .securityKey
        store.securityKeySetupCode = "synthetic-security-key-code"
        store.newVaultImageSizeMiB = 1
        await store.createVaultAsync()
        XCTAssertFalse(store.isLocked, store.statusMessage)
        XCTAssertTrue(store.securityKeySetupCode.isEmpty)
        XCTAssertEqual(store.displayedVaultMetadata?.mfa.method, .securityKey)
        await store.lockVault()
        XCTAssertNil(store.vaultMetadata)
        XCTAssertNil(store.displayedVaultMetadata)
        XCTAssertTrue(store.showUnlockCode)
        store.masterPassword = password
        store.mfaCode = "synthetic-security-key-code"
        await store.iCloudAccountChanged()
        XCTAssertTrue(store.masterPassword.isEmpty)
        XCTAssertTrue(store.mfaCode.isEmpty)
        XCTAssertTrue(store.isLocked)
        XCTAssertNil(store.displayedVaultMetadata)
    }

    func testToolbarUnlockAuthenticatesOpensVaultAndHonorsOriginalCapacity() async throws {
        let (store, directory) = try workspace()
        let url = service.vaultURL(in: directory)
        let code = "static-code-for-this-vault"
        store.masterPassword = password
        store.selectedMFAMethod = .securityKey
        store.securityKeySetupCode = code
        store.newVaultImageSizeMiB = 1
        await store.createVaultAsync()
        XCTAssertFalse(store.isLocked, store.statusMessage)
        XCTAssertTrue(store.isVaultPlaceholderSelected)
        XCTAssertFalse(store.canConvertVaultToImage)
        XCTAssertEqual(try Data(contentsOf: url).count, 1_048_576)
        await store.toggleLock()?.value
        XCTAssertTrue(store.isLocked)
        XCTAssertNil(store.displayedVaultMetadata)
        XCTAssertTrue(store.showUnlockCode)

        // Opening an empty image must stay in the vault, away from local files.
        store.masterPassword = password
        store.mfaCode = code
        await store.toggleLock()?.value
        XCTAssertFalse(store.isLocked, store.statusMessage)
        XCTAssertTrue(store.isVaultPlaceholderSelected)
        store.newVaultImageSizeMiB = 8
        store.createVaultBuffer()
        store.updateSelectedBody("Private note 🔑")
        await store.toggleLock()?.value
        XCTAssertTrue(store.isLocked)
        XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
        XCTAssertFalse(store.hasLockedDraft)
        XCTAssertEqual(try Data(contentsOf: url).count, 1_048_576)

        store.selectedBufferID = store.filteredFileBuffers.first?.id
        XCTAssertNil(store.toggleLock())
        XCTAssertTrue(store.isVaultPlaceholderSelected)
        for (enteredPassword, enteredCode) in [("Wrong key", code), (password, "")] {
            store.masterPassword = enteredPassword
            store.mfaCode = enteredCode
            await store.toggleLock()?.value
            XCTAssertTrue(store.isLocked)
            XCTAssertTrue(store.isVaultPlaceholderSelected)
            XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
            XCTAssertTrue(store.statusMessage.contains("Unlock failed"))
        }

        store.masterPassword = password
        store.mfaCode = code
        await store.toggleLock()?.value
        XCTAssertFalse(store.isLocked, store.statusMessage)
        XCTAssertEqual(store.vaultMetadata?.imageSizeMiB, 1)
        XCTAssertEqual(store.selectedBuffer?.location, .vault)
        XCTAssertEqual(store.selectedBuffer?.body, "Private note 🔑")
        XCTAssertTrue(store.masterPassword.isEmpty)
        XCTAssertTrue(store.mfaCode.isEmpty)
    }

    func testConversionRequiresExplicitActionAndPreservesPreviousVault() async throws {
        let (store, directory) = try workspace()
        let url = service.vaultURL(in: directory)
        let original = EditorBuffer(title: "Private", body: "Original text", location: .vault)
        let classic = VaultMetadata.create(passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password))
        try service.save(buffers: [original], password: password, directory: directory, metadata: classic)
        let before = try Data(contentsOf: url)
        store.masterPassword = password
        await store.unlockVault()
        XCTAssertTrue(store.canConvertVaultToImage)
        XCTAssertEqual(try Data(contentsOf: url), before)

        store.updateSelectedBody(String(repeating: "x", count: 1_048_576))
        store.newVaultImageSizeMiB = 1
        await store.convertVaultToImage()
        XCTAssertTrue(store.canConvertVaultToImage)
        XCTAssertTrue(store.hasUnsavedVaultChanges)
        XCTAssertFalse(store.offersVaultRecoveryCopy)
        XCTAssertEqual(try Data(contentsOf: url), before)

        store.updateSelectedBody("Edited before conversion")
        store.newVaultImageSizeMiB = 2
        await store.convertVaultToImage()
        XCTAssertFalse(store.canConvertVaultToImage, store.statusMessage)
        XCTAssertEqual(store.vaultMetadata?.imageSizeMiB, 2)
        XCTAssertFalse(store.hasUnsavedVaultChanges)
        XCTAssertEqual(try Data(contentsOf: url).count, 2 * 1_048_576)
        XCTAssertEqual(try Data(contentsOf: service.backupURL(in: directory)), before)
        store.newVaultImageSizeMiB = 4
        await store.convertVaultToImage()
        await store.lockVault()
        let reopened = try service.load(password: password, mfaCode: "", directory: directory)
        XCTAssertEqual(reopened.metadata?.imageSizeMiB, 2)
        XCTAssertEqual(reopened.buffers.first?.body, "Edited before conversion")
        XCTAssertEqual(try Data(contentsOf: service.backupURL(in: directory)), before)
    }

    func testFullImageKeepsEditsAndPriorFileUntilUserChoosesRecoveryCopy() async throws {
        let (store, directory) = try workspace()
        store.masterPassword = password
        store.selectedMFAMethod = .none
        store.newVaultImageSizeMiB = 1
        await store.createVaultAsync()
        let url = service.vaultURL(in: directory)
        let before = try Data(contentsOf: url)
        let oversizedText = String(repeating: "a", count: 1_048_576)
        store.createVaultBuffer()
        store.updateSelectedBody(oversizedText)
        await store.saveVaultChanges()
        XCTAssertTrue(store.hasUnsavedVaultChanges)
        XCTAssertTrue(store.offersVaultRecoveryCopy)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.backupURL(in: directory).path))

        let result = await store.saveEncryptedCopyAndLock(in: directory.deletingLastPathComponent())
        let copy = try XCTUnwrap(result, store.statusMessage)
        XCTAssertTrue(store.isLocked)
        XCTAssertEqual(try Data(contentsOf: url), before)
        let recovered = try service.load(password: password, mfaCode: "", directory: copy.deletingLastPathComponent())
        XCTAssertGreaterThan(try XCTUnwrap(recovered.metadata?.imageSizeMiB), 1)
        XCTAssertEqual(recovered.buffers.first?.body, oversizedText)
    }
}
