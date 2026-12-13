import AppKit
import XCTest
@testable import QMacsEditor

@MainActor
final class VaultLockRecoveryTests: XCTestCase {
    private let password = "Synthetic7!VaultPhrase#2026"
    private let service = FileVaultService()

    private func testRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qmacs-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func openWorkspace(at directory: URL, code: String = "") async throws -> WorkspaceStore {
        let root = directory.deletingLastPathComponent()
        let config = ConfigurationService(directory: root.appendingPathComponent("config-\(UUID().uuidString)"))
        var preferences = WorkspaceConfiguration()
        preferences.vaultDirectory = directory.path
        preferences.defaultFilesDirectory = root.path
        try config.save(preferences)
        let suite = "qmacs-lock-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(configurationService: config, legacyDefaults: defaults)
        store.masterPassword = password
        store.mfaCode = code
        await store.unlockVault()
        XCTAssertFalse(store.isLocked)
        return store
    }

    private func vaultAndBackupBytes(in directory: URL) throws -> [Data] {
        try [service.vaultURL(in: directory), service.backupURL(in: directory)].map { try Data(contentsOf: $0) }
    }

    func testCleanLockAndQuitWorkWithVaultOfflineAndPreserveBothFiles() async throws {
        let root = try testRoot()
        let directory = root.appendingPathComponent("vault", isDirectory: true)
        let moved = root.appendingPathComponent("offline", isDirectory: true)
        let earlier = try service.save(buffers: [], password: password, directory: directory)
        let document = EditorBuffer(title: "Private", body: "Saved text", location: .vault)
        try service.save(buffers: [document], password: password, directory: directory, metadata: earlier.metadata, expectedRevision: earlier.revision)
        let bytes = try vaultAndBackupBytes(in: directory)
        let online = try await openWorkspace(at: directory)
        await online.lockVault()
        XCTAssertTrue(online.isLocked)
        XCTAssertEqual(try vaultAndBackupBytes(in: directory), bytes)
        let explicit = try await openWorkspace(at: directory)
        let quitting = try await openWorkspace(at: directory)
        try FileManager.default.moveItem(at: directory, to: moved)

        await explicit.lockVault()
        XCTAssertTrue(explicit.isLocked)
        XCTAssertFalse(explicit.hasLockedDraft)
        XCTAssertTrue(explicit.filteredVaultBuffers.isEmpty)
        let canQuit = await quitting.prepareForTermination()
        XCTAssertTrue(canQuit)
        XCTAssertTrue(quitting.isLocked)
        XCTAssertFalse(quitting.hasLockedDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertEqual(try vaultAndBackupBytes(in: moved), bytes)
    }

    func testOfflineDirtyLockHidesContentAndRestoresEditsOnlyAfterOriginalAuthentication() async throws {
        let root = try testRoot()
        let directory = root.appendingPathComponent("vault", isDirectory: true)
        let moved = root.appendingPathComponent("offline", isDirectory: true)
        let original = EditorBuffer(title: "Private title", body: "Previously saved", location: .vault)
        let privateText = "Unpublished words from the draft"
        let code = "static-code-for-this-vault"
        let metadata = try await VaultIO().createMetadata(password: password, method: .securityKey, secret: "", code: "", keyCode: code)
        try service.save(buffers: [original], password: password, directory: directory, metadata: metadata)
        let originalBytes = try Data(contentsOf: service.vaultURL(in: directory))
        let store = try await openWorkspace(at: directory, code: code)
        store.updateSelectedBody(privateText)
        store.searchText = privateText
        XCTAssertEqual(store.filteredVaultBuffers.map(\.id), [original.id])
        store.lispScript = "(list-titles)"
        store.runLisp()
        XCTAssertTrue(store.lispOutput.contains(original.title))

        let editor = NSTextView(frame: .zero)
        editor.string = privateText
        let manager = EditorTextCommands.undoManager(for: original.id, textView: editor, isVaultDocument: true)
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: editor) { $0.string = original.body }
        manager.endUndoGrouping()
        XCTAssertTrue(manager.canUndo)
        try FileManager.default.moveItem(at: directory, to: moved)

        await store.lockVault()
        XCTAssertTrue(store.isLocked)
        XCTAssertTrue(store.hasLockedDraft)
        XCTAssertTrue(store.canUnlockVault)
        XCTAssertFalse(store.vaultExists)
        XCTAssertTrue(store.buffers.allSatisfy { $0.location == .file })
        XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
        XCTAssertTrue(store.isVaultPlaceholderSelected)
        XCTAssertTrue(store.searchText.isEmpty)
        XCTAssertTrue(store.lispOutput.isEmpty)
        XCTAssertTrue(editor.string.isEmpty)
        XCTAssertFalse(manager.canUndo)
        store.runLisp()
        XCTAssertFalse(store.lispOutput.contains(original.title))

        let canQuit = await store.prepareForTermination()
        XCTAssertFalse(canQuit)
        store.resetVaultDirectory()
        await Task.yield()
        XCTAssertEqual(store.vaultDirectoryPath, directory.path)
        store.masterPassword = "Different8!CreationPhrase#2026"
        store.selectedMFAMethod = .none
        await store.createVaultAsync()
        XCTAssertTrue(store.isLocked)
        XCTAssertTrue(store.hasLockedDraft)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

        for (enteredPassword, enteredCode) in [("Incorrect", code), (password, ""), (password, "wrong-code")] {
            store.masterPassword = enteredPassword
            store.mfaCode = enteredCode
            await store.unlockVault()
            XCTAssertTrue(store.isLocked)
            XCTAssertTrue(store.hasLockedDraft)
            XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
        }
        store.masterPassword = password
        store.mfaCode = code
        await store.unlockVault()
        XCTAssertFalse(store.isLocked)
        XCTAssertFalse(store.hasLockedDraft)
        XCTAssertEqual(store.selectedBuffer?.id, original.id)
        XCTAssertEqual(store.selectedBuffer?.body, privateText)
        XCTAssertTrue(store.hasUnsavedVaultChanges)
        store.updateSelectedBody(original.body)
        XCTAssertFalse(store.hasUnsavedVaultChanges)
        store.updateSelectedBody(privateText)
        XCTAssertTrue(store.hasUnsavedVaultChanges)

        try FileManager.default.moveItem(at: moved, to: directory)
        await store.saveVaultChanges()
        XCTAssertFalse(store.hasUnsavedVaultChanges)
        XCTAssertFalse(store.offersVaultRecoveryCopy)
        let loaded = try service.load(password: password, mfaCode: code, directory: directory)
        XCTAssertEqual(loaded.buffers.map(\.body), [privateText])
        XCTAssertEqual(try Data(contentsOf: service.backupURL(in: directory)), originalBytes)
    }

    func testStaleSessionCanSaveAnEncryptedCopyWithoutReplacingTheOtherSessionsFiles() async throws {
        let root = try testRoot()
        let directory = root.appendingPathComponent("vault", isDirectory: true)
        let original = EditorBuffer(title: "Shared", body: "Initial revision", location: .vault)
        try service.save(buffers: [original], password: password, directory: directory)
        let stale = try await openWorkspace(at: directory)
        let other = try await openWorkspace(at: directory)
        stale.updateSelectedBody("My unsaved version")
        other.updateSelectedBody("Other session saved")
        await other.saveVaultChanges()
        let bytes = try vaultAndBackupBytes(in: directory)

        await stale.saveVaultChanges()
        XCTAssertTrue(stale.hasUnsavedVaultChanges)
        XCTAssertTrue(stale.offersVaultRecoveryCopy)
        XCTAssertEqual(try vaultAndBackupBytes(in: directory), bytes)
        await stale.lockVault()
        XCTAssertTrue(stale.isLocked)
        XCTAssertTrue(stale.hasLockedDraft)
        XCTAssertEqual(try vaultAndBackupBytes(in: directory), bytes)
        stale.masterPassword = password
        await stale.unlockVault()
        XCTAssertFalse(stale.isLocked)
        XCTAssertEqual(stale.selectedBuffer?.body, "My unsaved version")

        let invalidDestination = root.appendingPathComponent("ordinary-file")
        try Data("unchanged".utf8).write(to: invalidDestination)
        let failedCopy = await stale.saveEncryptedCopyAndLock(in: invalidDestination)
        XCTAssertNil(failedCopy)
        XCTAssertFalse(stale.isLocked)
        XCTAssertTrue(stale.hasUnsavedVaultChanges)
        XCTAssertTrue(stale.offersVaultRecoveryCopy)
        XCTAssertEqual(try Data(contentsOf: invalidDestination), Data("unchanged".utf8))
        let result = await stale.saveEncryptedCopyAndLock(in: root)
        let copy = try XCTUnwrap(result)
        XCTAssertTrue(stale.isLocked)
        XCTAssertFalse(stale.hasLockedDraft)
        XCTAssertFalse(stale.offersVaultRecoveryCopy)
        XCTAssertTrue(stale.filteredVaultBuffers.isEmpty)
        XCTAssertNotEqual(copy, service.vaultURL(in: directory))
        let recovered = try service.load(password: password, mfaCode: "", directory: copy.deletingLastPathComponent())
        XCTAssertEqual(recovered.buffers.map(\.body), ["My unsaved version"])
        XCTAssertEqual(try vaultAndBackupBytes(in: directory), bytes)
        XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: directory).buffers.map(\.body), ["Other session saved"])
    }
}
