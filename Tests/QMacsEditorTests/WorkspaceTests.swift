import Foundation
import XCTest
@testable import QMacsEditor

final class WorkspaceTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qmacs-workspace-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func defaults() -> UserDefaults {
        let name = "qmacs-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    @MainActor
    func testLaunchIsOneEmptyMarkdownFileWithLockedSeparateVault() throws {
        let store = WorkspaceStore(configurationService: ConfigurationService(directory: try directory()), legacyDefaults: defaults())
        XCTAssertEqual(store.buffers.count, 1)
        XCTAssertEqual(store.selectedBuffer?.title, "Untitled.md")
        XCTAssertEqual(store.selectedBuffer?.body, "")
        XCTAssertEqual(store.selectedBuffer?.location, .file)
        XCTAssertEqual(store.activeSyntaxProfile.id, SyntaxProfile.markdown.id)
        XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
        XCTAssertTrue(store.isLocked)
    }

    @MainActor
    func testNewFilesHaveNoArtificialCountLimitAndStayOutsideVault() throws {
        let store = WorkspaceStore(configurationService: ConfigurationService(directory: try directory()), legacyDefaults: defaults())
        for _ in 0..<1000 { store.createBuffer() }
        XCTAssertEqual(store.filteredFileBuffers.count, 1001)
        XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
        XCTAssertTrue(store.filteredFileBuffers.allSatisfy { $0.title.hasSuffix(".md") })
        XCTAssertEqual(Set(store.filteredFileBuffers.map(\.title)).count, 1001)
    }

    @MainActor
    func testRenamingAnEmptyUntitledDocumentCountsAsUnsaved() throws {
        let store = WorkspaceStore(configurationService: ConfigurationService(directory: try directory()), legacyDefaults: defaults())
        XCTAssertFalse(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        store.updateSelectedTitle("My new note.md")
        XCTAssertTrue(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
    }

    @MainActor
    func testAppManagedFilesCannotBeOpenedAsOrdinaryDocuments() throws {
        let root = try directory()
        let config = ConfigurationService(directory: root)
        var preferences = WorkspaceConfiguration()
        preferences.vaultDirectory = root.path
        try config.save(preferences)
        let store = WorkspaceStore(configurationService: config, legacyDefaults: defaults())
        store.openFiles(at: [config.fileURL, FileVaultService().vaultURL(in: root), FileVaultService().backupURL(in: root)])
        XCTAssertEqual(store.filteredFileBuffers.count, 1)
        XCTAssertTrue(store.statusMessage.contains("managed by Qmacs"))
    }

    @MainActor
    func testLocalFilesCannotHoldVaultSnapshots() throws {
        let store = WorkspaceStore(configurationService: ConfigurationService(directory: try directory()), legacyDefaults: defaults())
        store.saveEncryptedSnapshot()
        XCTAssertNil(store.selectedBuffer?.encryptedSnapshot)
        XCTAssertTrue(store.statusMessage.contains("vault documents"))
    }

    @MainActor
    func testLockRequestDuringUnlockIsHonoredAfterTheOperation() async throws {
        let root = try directory()
        let password = "Strong-Example-Password-42!"
        try FileVaultService().save(buffers: [], password: password, directory: root)
        var configuration = WorkspaceConfiguration()
        configuration.vaultDirectory = root.path
        let config = ConfigurationService(directory: root.appendingPathComponent("config"))
        try config.save(configuration)
        let store = WorkspaceStore(configurationService: config, legacyDefaults: defaults())
        store.masterPassword = password
        let unlocking = Task { await store.unlockVault() }
        while !store.isBusy { await Task.yield() }
        await store.lockVault()
        await unlocking.value
        let deadline = Date().addingTimeInterval(10)
        while (!store.isLocked || store.isBusy) && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.isLocked)
        XCTAssertFalse(store.isBusy)
        XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
    }

    func testStaticCodeNormalizationMatchesUnlockVerification() async throws {
        let root = try directory()
        let password = "Strong-Example-Password-42!"
        let io = VaultIO()
        let metadata = try await io.createMetadata(password: password, method: .securityKey, secret: "", code: "", keyCode: "  sixteen-character-static-code  \n")
        _ = try await io.save(buffers: [], password: password, directory: root, metadata: metadata)
        _ = try await io.load(password: password, code: "sixteen-character-static-code", directory: root)
    }

    func testPasswordRotationRewrapsVaultAndEverySnapshot() async throws {
        let root = try directory()
        let old = "Strong-Example-Password-42!"
        let next = "New-Strong-Example-Password-93!"
        let io = VaultIO()
        let snapshotText = "Snapshot before edit\0after"
        let snapshot = try await io.encrypt(snapshotText, password: old)
        let document = EditorBuffer(title: "Secret.md", body: "Edited document", location: .vault, encryptedSnapshot: snapshot)
        let saved = try await io.save(buffers: [document], password: old, directory: root, metadata: nil)
        let rotated = try await io.rotate(buffers: [document], metadata: saved.metadata, oldPassword: old, newPassword: next, directory: root, expectedRevision: saved.revision)
        let loaded = try await io.load(password: next, code: "", directory: root)
        XCTAssertEqual(loaded.buffers.first?.body, "Edited document")
        XCTAssertEqual(rotated.metadata.rotationCount, 1)
        let restored = try await io.decrypt(XCTUnwrap(loaded.buffers.first?.encryptedSnapshot), password: next)
        XCTAssertEqual(restored, snapshotText)
        XCTAssertThrowsError(try FileVaultService().load(password: old, mfaCode: "", directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: FileVaultService().backupURL(in: root).path))
    }

    func testFailedVaultWritePreservesTheReadableOriginal() throws {
        let root = try directory()
        let password = "Strong-Example-Password-42!"
        let service = FileVaultService()
        let original = EditorBuffer(title: "Keep.md", body: "Original", location: .vault)
        let saved = try service.save(buffers: [original], password: password, directory: root)
        let before = try Data(contentsOf: service.vaultURL(in: root))
        // A directory at the backup destination prevents the atomic backup write.
        try FileManager.default.createDirectory(at: service.backupURL(in: root), withIntermediateDirectories: false)
        XCTAssertThrowsError(try service.save(buffers: [EditorBuffer(title: "New.md", body: "Changed", location: .vault)], password: password, directory: root, metadata: saved.metadata, expectedRevision: saved.revision))
        XCTAssertEqual(try Data(contentsOf: service.vaultURL(in: root)), before)
        XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: root).buffers.first?.body, "Original")
    }

    @MainActor
    func testConfigurationRoundTripDoesNotContainCredentialsOrText() throws {
        let root = try directory()
        let config = ConfigurationService(directory: root)
        let old = defaults()
        let store = WorkspaceStore(configurationService: config, legacyDefaults: old)
        let chosen = root.appendingPathComponent("files").path
        store.defaultFilesDirectoryPath = chosen
        store.autoLockMinutes = 3
        store.masterPassword = "Never serialize this secret"
        store.updateSelectedBody("Never serialize document body")
        let reopened = WorkspaceStore(configurationService: config, legacyDefaults: old)
        XCTAssertEqual(reopened.defaultFilesDirectoryPath, chosen)
        XCTAssertEqual(reopened.autoLockMinutes, 3)
        XCTAssertEqual(reopened.selectedBuffer?.body, "")
        let json = try String(contentsOf: config.fileURL, encoding: .utf8)
        XCTAssertFalse(json.contains("Never serialize"))
        XCTAssertEqual(config.fileURL.lastPathComponent, "config.json")
        let permissions = try FileManager.default.attributesOfItem(atPath: config.fileURL.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    @MainActor
    func testOpenSameFileReusesItsDocumentAndPreservesEdits() throws {
        let root = try directory()
        let file = root.appendingPathComponent("note.md")
        try Data("Original".utf8).write(to: file)
        let store = WorkspaceStore(configurationService: ConfigurationService(directory: root.appendingPathComponent("config")), legacyDefaults: defaults())
        store.openFiles(at: [file])
        let id = store.selectedBufferID
        store.updateSelectedBody("Unsaved edit")
        store.openFiles(at: [file])
        XCTAssertEqual(store.selectedBufferID, id)
        XCTAssertEqual(store.selectedBuffer?.body, "Unsaved edit")
        XCTAssertEqual(store.filteredFileBuffers.count, 2)
        XCTAssertTrue(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        store.saveSelectedBuffer()
        XCTAssertFalse(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Unsaved edit")
    }

    @MainActor
    func testCloseSavedVaultDocumentDoesNotDeleteOrRewriteVault() async throws {
        let root = try directory()
        let password = "Strong-Example-Password-42!"
        let original = EditorBuffer(title: "Saved secret.md", body: "Keep me", location: .vault)
        let service = FileVaultService()
        try service.save(buffers: [original], password: password, directory: root)
        var configuration = WorkspaceConfiguration()
        configuration.vaultDirectory = root.path
        let config = ConfigurationService(directory: root.appendingPathComponent("config"))
        try config.save(configuration)
        let store = WorkspaceStore(configurationService: config, legacyDefaults: defaults())
        store.masterPassword = password
        await store.unlockVault()
        XCTAssertFalse(store.isLocked)
        let before = try Data(contentsOf: service.vaultURL(in: root))
        store.closeSelectedBuffer()
        XCTAssertTrue(store.filteredVaultBuffers.isEmpty)
        XCTAssertEqual(store.buffers.filter { $0.location == .vault }.count, 1)
        XCTAssertEqual(try Data(contentsOf: service.vaultURL(in: root)), before)
        store.showAllVaultBuffers()
        XCTAssertEqual(store.filteredVaultBuffers.count, 1)
        await store.lockVault()
        XCTAssertTrue(store.isLocked)
        let loaded = try service.load(password: password, mfaCode: "", directory: root)
        XCTAssertEqual(loaded.buffers.map(\.body), ["Keep me"])
    }

    @MainActor
    func testSaveAsCannotOverwriteAnotherOpenDocumentEvenThroughASymlink() throws {
        let root = try directory()
        let file = root.appendingPathComponent("note.md")
        let alias = root.appendingPathComponent("alias.md")
        try Data("Disk original".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
        let store = WorkspaceStore(configurationService: ConfigurationService(directory: root.appendingPathComponent("config")), legacyDefaults: defaults())
        store.openFiles(at: [file])
        store.updateSelectedBody("Unsaved A")
        let original = try XCTUnwrap(store.selectedBuffer)
        store.createBuffer()
        store.updateSelectedBody("Unsaved B")
        let source = try XCTUnwrap(store.selectedBuffer)
        let signature = try BufferFileService.diskSignature(at: file)
        for target in [file, alias] {
            let selection = BufferFileService.SaveSelection(url: target, kind: .note, fileExtension: "md", targetDiskSignature: signature)
            XCTAssertNil(try store.writeLocalBuffer(source, selection: selection))
            XCTAssertTrue(store.statusMessage.contains("already open"))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Disk original")
            XCTAssertEqual(store.buffers.first(where: { $0.id == original.id })?.body, "Unsaved A")
            XCTAssertEqual(store.selectedBufferID, source.id)
            XCTAssertEqual(store.selectedBuffer?.body, "Unsaved B")
            XCTAssertNil(store.selectedBuffer?.sourcePath)
            XCTAssertTrue(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        }
        let ownDestination = BufferFileService.SaveSelection(url: file, kind: .note, fileExtension: "md", targetDiskSignature: signature)
        XCTAssertNotNil(try store.writeLocalBuffer(original, selection: ownDestination))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Unsaved A")
    }

    @MainActor
    func testEditingPasswordFieldCannotRekeyAnUnlockedSession() async throws {
        let root = try directory()
        let password = "Strong-Example-Password-42!"
        let service = FileVaultService()
        try service.save(buffers: [EditorBuffer(title: "note.md", body: "Before", location: .vault)], password: password, directory: root)
        var configuration = WorkspaceConfiguration()
        configuration.vaultDirectory = root.path
        let config = ConfigurationService(directory: root.appendingPathComponent("config"))
        try config.save(configuration)
        let store = WorkspaceStore(configurationService: config, legacyDefaults: defaults())
        store.masterPassword = password
        await store.unlockVault()
        store.masterPassword = "Different password typed into the UI"
        store.updateSelectedBody("After")
        await store.lockVault()
        XCTAssertTrue(store.isLocked)
        XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: root).buffers.map(\.body), ["After"])
        XCTAssertThrowsError(try service.load(password: "Different password typed into the UI", mfaCode: "", directory: root))
    }

    func testIdlePolicyUsesElapsedTimeAndResetsOnActivity() {
        let start = Date(timeIntervalSince1970: 0)
        var policy = IdleLockPolicy(now: start)
        XCTAssertFalse(policy.shouldLock(at: start.addingTimeInterval(59), minutes: 1))
        XCTAssertTrue(policy.shouldLock(at: start.addingTimeInterval(60), minutes: 1))
        policy.recordActivity(at: start.addingTimeInterval(59))
        XCTAssertFalse(policy.shouldLock(at: start.addingTimeInterval(61), minutes: 1))
    }

    func testCorruptedConfigurationIsNotSilentlyOverwrittenByLoad() throws {
        let root = try directory()
        let service = ConfigurationService(directory: root)
        let invalid = Data("{broken".utf8)
        try invalid.write(to: service.fileURL)
        XCTAssertThrowsError(try service.load(legacyDefaults: defaults()))
        XCTAssertEqual(try Data(contentsOf: service.fileURL), invalid)
    }

    func testUnsupportedConfigurationVersionIsBackedUpBeforeNewPreferences() throws {
        let root = try directory()
        let service = ConfigurationService(directory: root)
        var future = WorkspaceConfiguration()
        future.version = 99
        let original = try JSONEncoder().encode(future)
        try original.write(to: service.fileURL)
        XCTAssertThrowsError(try service.load(legacyDefaults: defaults()))
        try service.save(WorkspaceConfiguration())
        let backups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("config-invalid-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
    }
}
