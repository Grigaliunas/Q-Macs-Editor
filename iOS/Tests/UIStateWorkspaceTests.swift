import Foundation
import XCTest
@testable import QmacsMobile

@MainActor
final class UIStateWorkspaceTests: XCTestCase {
    private let passphrase = "Misty!Ocean7 lanterns glow"

    func testInterruptedEditsRestoreEncryptedAndCannotOverwriteOtherDevice() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "QmacsMobileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = MobileVaultStorage(defaults: defaults, networkAvailable: { true }, cloudInventory: { _ in false }) {
            MobileVaultStorage.CloudFolder(directory: root.appendingPathComponent("Cloud"), identity: "test")
        }
        let journal = WorkspaceJournal(directory: root.appendingPathComponent("Private"))
        let codec = MobileVaultCodec()
        let first = MobileWorkspace(storage: storage, codec: codec, journal: journal)
        await first.start()
        XCTAssertEqual(first.phase, .empty)
        await first.createVault(password: passphrase, imageSizeMiB: 2)
        let id = try XCTUnwrap(first.addNote())
        first.edit(id, title: "Test", body: "unique local draft marker")
        XCTAssertFalse(first.canChangeLocation)
        await first.background()
        XCTAssertEqual(first.phase, .locked)
        XCTAssertTrue(first.notes.isEmpty)
        let checkpoint = try XCTUnwrap(journal.read())
        XCTAssertEqual(checkpoint.encryptedVault.count, 2 * 1024 * 1024)
        XCTAssertNil(checkpoint.encryptedVault.range(of: Data("unique local draft marker".utf8)))
        XCTAssertNil(try Data(contentsOf: journal.file).range(of: Data("unique local draft marker".utf8)))

        let previous = try await storage.read()
        let remoteNote = EditorBuffer(title: "Changed elsewhere", body: "server edit", location: .vault)
        var remote = try await codec.open(try XCTUnwrap(previous.data), password: passphrase)
        remote.buffers.append(remoteNote)
        let remoteBytes = try await codec.seal(remote, password: passphrase)
        _ = try await storage.write(remoteBytes, replacing: previous)

        let restored = MobileWorkspace(storage: storage, codec: codec, journal: journal)
        await restored.start()
        await restored.unlock(password: passphrase, code: "")
        XCTAssertEqual(restored.notes.first?.body, "unique local draft marker")
        await restored.save()
        XCTAssertTrue(restored.dirty)
        XCTAssertNotNil(restored.failure)
        let failedCheckpoint = try XCTUnwrap(journal.read())
        restored.edit(id, body: "Updated recovery after conflict")
        let deadline = Date().addingTimeInterval(15)
        while try journal.read()?.encryptedVault == failedCheckpoint.encryptedVault && Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let afterFailure = try XCTUnwrap(journal.read())
        let afterFailureVault = try await codec.open(afterFailure.encryptedVault, password: passphrase)
        XCTAssertEqual(afterFailureVault.buffers.first?.body, "Updated recovery after conflict")
        let saved = try await storage.read()
        XCTAssertEqual(saved.data, remoteBytes)
        let exported = try await restored.exportBytes()
        XCTAssertEqual(exported.count, 2 * 1024 * 1024)
        let recovered = try await codec.open(exported, password: passphrase)
        XCTAssertEqual(recovered.buffers.first?.body, "Updated recovery after conflict")
        await restored.discardAndReload()
        XCTAssertNil(try journal.read())
        await restored.unlock(password: passphrase, code: "")
        XCTAssertEqual(restored.notes.first?.id, remoteNote.id)
    }

    func testBackgroundingDuringWriteRebasesTheNewerEditsOnTheSuccessfulWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "QmacsMobileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = MobileVaultStorage(defaults: defaults, networkAvailable: { true }, cloudInventory: { _ in false }) {
            MobileVaultStorage.CloudFolder(directory: root.appendingPathComponent("Cloud"), identity: "test")
        }
        let gate = PendingWrite()
        let journal = WorkspaceJournal(directory: root.appendingPathComponent("Private"))
        let model = MobileWorkspace(storage: storage, journal: journal) { bytes, base in
            await gate.pauseIfRequested()
            return try await storage.write(bytes, replacing: base)
        }
        await model.start()
        await model.createVault(password: passphrase, imageSizeMiB: 1)
        let id = try XCTUnwrap(model.addNote())
        model.edit(id, body: "Version one")
        await gate.arm()
        let save = Task { await model.save() }
        await gate.waitForWrite()
        model.edit(id, body: "Newer edits during save")
        let lock = Task { await model.background() }
        while !model.obscured { await Task.yield() }
        await gate.release()
        await save.value
        await lock.value
        let actual = try await storage.read()
        let checkpoint = try XCTUnwrap(journal.read())
        XCTAssertEqual(checkpoint.baseDigest, MobileWorkspace.digest(actual.data))
        model.foreground()
        await model.unlock(password: passphrase, code: "")
        XCTAssertEqual(model.notes.first?.body, "Newer edits during save")
        await model.save()
        XCTAssertFalse(model.dirty)
        XCTAssertNil(model.failure)
    }

    func testSuccessfulSaveClearsTheCheckpointAndSurvivesLock() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "QmacsMobileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = MobileVaultStorage(defaults: defaults, networkAvailable: { true }, cloudInventory: { _ in false }) {
            MobileVaultStorage.CloudFolder(directory: root.appendingPathComponent("Cloud"), identity: "test")
        }
        let journal = WorkspaceJournal(directory: root.appendingPathComponent("Private"))
        let model = MobileWorkspace(storage: storage, journal: journal)
        await model.start()
        await model.createVault(password: passphrase, imageSizeMiB: 1)
        let note = try XCTUnwrap(model.addNote())
        model.edit(note, body: "Saved before locking")
        await model.save()
        XCTAssertFalse(model.dirty)
        XCTAssertNil(try journal.read())
        await model.lock()
        XCTAssertTrue(model.notes.isEmpty)
        XCTAssertNil(model.imageSizeMiB)
        await model.unlock(password: "Another!Password9", code: "")
        XCTAssertEqual(model.phase, .locked)
        XCTAssertTrue(model.notes.isEmpty)
        await model.unlock(password: passphrase, code: "")
        XCTAssertEqual(model.imageSizeMiB, 1)
        XCTAssertEqual(model.notes.first?.body, "Saved before locking")
        XCTAssertTrue(model.canChangeLocation)
    }

    func testLostWriteAcknowledgmentDoesNotConflictWithNewerLocalEditsAfterRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "QmacsMobileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = MobileVaultStorage(defaults: defaults, networkAvailable: { true }, cloudInventory: { _ in false }) {
            MobileVaultStorage.CloudFolder(directory: root.appendingPathComponent("Cloud"), identity: "test")
        }
        let journal = WorkspaceJournal(directory: root.appendingPathComponent("Private"))
        let model = MobileWorkspace(storage: storage, journal: journal) { bytes, snapshot in
            let updated = try await storage.write(bytes, replacing: snapshot)
            if snapshot.data != nil { throw URLError(.networkConnectionLost) }
            return updated
        }
        await model.start()
        await model.createVault(password: passphrase, imageSizeMiB: 1)
        let id = try XCTUnwrap(model.addNote())
        model.edit(id, body: "Committed remotely")
        await model.save()
        XCTAssertNotNil(model.failure)
        model.edit(id, body: "Newer local edits")
        await model.background()

        let reopened = MobileWorkspace(storage: storage, journal: journal)
        await reopened.start()
        await reopened.unlock(password: passphrase, code: "")
        XCTAssertNil(reopened.failure)
        XCTAssertEqual(reopened.notes.first?.body, "Newer local edits")
        await reopened.save()
        XCTAssertFalse(reopened.dirty)
        XCTAssertNil(reopened.failure)
    }

    func testUnlockNeverCreatesAndFullImagePreservesLastSaveUntilEditsFit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "QmacsMobileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let storage = MobileVaultStorage(defaults: defaults, networkAvailable: { true }, cloudInventory: { _ in false }) {
            MobileVaultStorage.CloudFolder(directory: root.appendingPathComponent("Cloud"), identity: "test")
        }
        let model = MobileWorkspace(storage: storage, journal: WorkspaceJournal(directory: root.appendingPathComponent("Private")))
        await model.start()
        await model.unlock(password: passphrase, code: "")
        await model.createVault(password: passphrase, imageSizeMiB: 0)
        let empty = try await storage.read()
        XCTAssertEqual(model.phase, .empty)
        XCTAssertNil(empty.data)

        await model.createVault(password: passphrase, imageSizeMiB: 1)
        let initial = try await storage.read()
        XCTAssertEqual(initial.data?.count, 1024 * 1024)
        let id = try XCTUnwrap(model.addNote())
        model.edit(id, body: String(repeating: "x", count: 1024 * 1024))
        await model.save()
        XCTAssertTrue(model.dirty)
        XCTAssertNotNil(model.failure)
        await model.lock()
        XCTAssertTrue(model.obscured)
        XCTAssertEqual(model.phase, .locked)
        XCTAssertTrue(model.notes.isEmpty)
        let unchanged = try await storage.read()
        XCTAssertEqual(unchanged.data, initial.data)
        await model.unlock(password: "Another!Password9", code: "")
        XCTAssertFalse(model.canEdit)
        XCTAssertTrue(model.notes.isEmpty)
        await model.unlock(password: passphrase, code: "")
        XCTAssertTrue(model.canEdit)
        XCTAssertEqual(model.notes.first?.body.utf8.count, 1024 * 1024)
        model.edit(id, body: "Fits again")
        await model.save()
        XCTAssertFalse(model.dirty)
        let final = try await storage.read()
        XCTAssertEqual(final.data?.count, initial.data?.count)
        await model.lock()
        await model.unlock(password: passphrase, code: "")
        XCTAssertEqual(model.notes.first?.body, "Fits again")
    }
}

private actor PendingWrite {
    private var armed = false
    private var paused: CheckedContinuation<Void, Never>?
    private var waiter: CheckedContinuation<Void, Never>?

    func arm() { armed = true }

    func pauseIfRequested() async {
        guard armed else { return }
        armed = false
        await withCheckedContinuation { continuation in
            paused = continuation
            waiter?.resume()
            waiter = nil
        }
    }

    func waitForWrite() async {
        if paused == nil { await withCheckedContinuation { waiter = $0 } }
    }

    func release() {
        paused?.resume()
        paused = nil
    }
}
