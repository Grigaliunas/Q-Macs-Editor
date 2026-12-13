import Foundation
import XCTest
@testable import QMacsEditor

@MainActor
final class VaultCrashRecoveryTests: XCTestCase {
    private let password = "Synthetic7!CrashPhrase"
    private let code = "Synthetic static unlock code"
    private let service = FileVaultService()

    private struct Fixture {
        let root: URL
        let source: URL
        let recovery: URL
        let config: ConfigurationService
        let defaults: UserDefaults

        @MainActor func launch() -> WorkspaceStore {
            WorkspaceStore(configurationService: config, legacyDefaults: defaults, recoveryRoot: recovery)
        }

        func checkpoints() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: recovery, includingPropertiesForKeys: nil)
                .map { $0.appendingPathComponent(VaultIO.recoveryDraftFilename) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    private func fixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-crash-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("source", isDirectory: true)
        let config = ConfigurationService(directory: root.appendingPathComponent("config"))
        var preferences = WorkspaceConfiguration()
        preferences.vaultDirectory = source.path
        preferences.defaultFilesDirectory = root.path
        try config.save(preferences)
        let suite = "vault-crash-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: root)
        }
        let metadata = try await VaultIO().createMetadata(password: password, method: .securityKey, secret: "", code: "", keyCode: code)
        let document = EditorBuffer(title: "Private document", body: "Original", location: .vault)
        try service.save(buffers: [document], password: password, directory: source, metadata: metadata)
        return Fixture(root: root, source: source, recovery: root.appendingPathComponent("journals"), config: config, defaults: defaults)
    }

    private func unlock(_ store: WorkspaceStore) async {
        store.masterPassword = password
        store.mfaCode = code
        await store.unlockVault()
        XCTAssertFalse(store.isLocked)
    }

    func testRestartRequiresOriginalCredentialsAndEncryptedCopyKeepsExternallyChangedVault() async throws {
        let fixture = try await fixture()
        let draftBody = "Recover my completed vault edit"
        weak var firstSession: WorkspaceStore?
        do {
            let first = fixture.launch()
            firstSession = first
            await unlock(first)
            first.updateSelectedBody(draftBody)
            await first.flushDraftRecovery()
            XCTAssertNil(first.checkpointError)
            XCTAssertEqual(try fixture.checkpoints().count, 1)
        }
        XCTAssertNil(firstSession)
        let opening = try service.load(password: password, mfaCode: code, directory: fixture.source)
        let external = EditorBuffer(title: "Different revision", body: "Written by another session", location: .vault)
        try service.save(buffers: [external], password: password, directory: fixture.source,
                         metadata: opening.metadata, expectedRevision: opening.revision)
        let sourceURL = service.vaultURL(in: fixture.source)
        let backupURL = service.backupURL(in: fixture.source)
        let sourceBytes = try Data(contentsOf: sourceURL)
        let backupBytes = try Data(contentsOf: backupURL)

        do {
            let second = fixture.launch()
            XCTAssertTrue(second.isLocked)
            XCTAssertTrue(second.filteredVaultBuffers.isEmpty)
            XCTAssertEqual(second.pendingCrashDrafts.count, 1)
            let item = try XCTUnwrap(second.pendingCrashDrafts.first)
            XCTAssertTrue(item.isVault)
            for (phrase, suppliedCode) in [("Wrong password", code), (password, ""), (password, "wrong code")] {
                await second.restoreCrashDraft(item, password: phrase, code: suppliedCode)
                XCTAssertTrue(second.isLocked)
                XCTAssertTrue(second.filteredVaultBuffers.isEmpty)
                XCTAssertEqual(second.pendingCrashDrafts, [item])
                XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.path))
            }
            await second.restoreCrashDraft(item, password: password, code: code)
            XCTAssertFalse(second.isLocked)
            XCTAssertEqual(second.selectedBuffer?.body, draftBody)
            XCTAssertTrue(second.hasUnsavedVaultChanges)
            XCTAssertTrue(second.offersVaultRecoveryCopy)
            XCTAssertTrue(second.pendingCrashDrafts.isEmpty)

            await second.saveVaultChanges()
            XCTAssertTrue(second.hasUnsavedVaultChanges)
            XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBytes)
            let exported = await second.saveEncryptedCopyAndLock(in: fixture.root)
            let copy = try XCTUnwrap(exported).deletingLastPathComponent()
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: copy))
            XCTAssertEqual(try service.load(password: password, mfaCode: code, directory: copy).buffers.first?.body, draftBody)
            XCTAssertTrue(second.isLocked)
            XCTAssertTrue(second.filteredVaultBuffers.isEmpty)
            XCTAssertTrue(try fixture.checkpoints().isEmpty)
        }
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBytes)
        XCTAssertEqual(try Data(contentsOf: backupURL), backupBytes)
        XCTAssertTrue(fixture.launch().pendingCrashDrafts.isEmpty)
    }

    func testSuccessfulSaveAndCleanLockLeaveNoStaleCheckpoint() async throws {
        let fixture = try await fixture()
        do {
            let first = fixture.launch()
            await unlock(first)
            first.updateSelectedBody("Saved update")
            await first.flushDraftRecovery()
            XCTAssertEqual(try fixture.checkpoints().count, 1)
            await first.saveVaultChanges()
            XCTAssertTrue(try fixture.checkpoints().isEmpty)
            XCTAssertFalse(first.hasUnsavedVaultChanges)
            let main = service.vaultURL(in: fixture.source)
            let committed = try Data(contentsOf: main)
            await first.lockVault()
            XCTAssertTrue(first.isLocked)
            XCTAssertTrue(try fixture.checkpoints().isEmpty)
            XCTAssertEqual(try Data(contentsOf: main), committed)
        }
        XCTAssertTrue(fixture.launch().pendingCrashDrafts.isEmpty)
        XCTAssertEqual(try service.load(password: password, mfaCode: code, directory: fixture.source).buffers.first?.body, "Saved update")
    }

    func testFailedLockWithSourceOfflineCheckpointsLatestEditBeforeSessionEnds() async throws {
        let fixture = try await fixture()
        let moved = fixture.root.appendingPathComponent("offline")
        let latest = "Last edit before screen lock"
        do {
            let first = fixture.launch()
            await unlock(first)
            first.updateSelectedBody("Earlier checkpoint")
            await first.flushDraftRecovery()
            try FileManager.default.moveItem(at: fixture.source, to: moved)
            first.updateSelectedBody(latest)
            await first.lockVault()
            XCTAssertTrue(first.isLocked)
            XCTAssertTrue(first.hasLockedDraft)
            XCTAssertTrue(first.filteredVaultBuffers.isEmpty)
            XCTAssertNil(first.checkpointError)
            XCTAssertEqual(try fixture.checkpoints().count, 1)
        }
        let second = fixture.launch()
        XCTAssertFalse(second.vaultExists)
        XCTAssertTrue(second.isLocked)
        let item = try XCTUnwrap(second.pendingCrashDrafts.first)
        await second.restoreCrashDraft(item, password: password, code: code)
        XCTAssertEqual(second.selectedBuffer?.body, latest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        XCTAssertEqual(try service.load(password: password, mfaCode: code, directory: moved).buffers.first?.body, "Original")
    }
}
