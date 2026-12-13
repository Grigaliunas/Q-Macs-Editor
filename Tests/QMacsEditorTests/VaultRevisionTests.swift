import Foundation
import XCTest
@testable import QMacsEditor

final class VaultRevisionTests: XCTestCase {
    private let password = "Synthetic7!RevisionPhrase"

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qmacs-revision-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testStaleSessionConflictsBeforeChangingVaultOrBackupAndCanRecoverWithSameUnlockPolicy() throws {
        let directory = try temporaryDirectory()
        let service = FileVaultService()
        let code = "Synthetic static code"
        let metadata = VaultMetadata.create(
            passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password),
            mfa: .securityKey(verifier: try QMacsCoreBridge.createPasswordVerifier(password: code))
        )
        let original = try service.save(buffers: [], password: password, directory: directory, metadata: metadata)
        let stale = try service.load(password: password, mfaCode: code, directory: directory)
        XCTAssertEqual(stale.revision, original.revision)
        let onDisk = EditorBuffer(title: "On disk", body: "New external version", location: .vault)
        let edit = EditorBuffer(title: "Local edit", body: "Retained draft", location: .vault)
        let newer = try service.save(buffers: [onDisk], password: password, directory: directory,
                                     metadata: original.metadata, expectedRevision: original.revision)
        XCTAssertNotEqual(newer.revision, original.revision)
        let main = service.vaultURL(in: directory)
        let backup = service.backupURL(in: directory)
        let externalBytes = try Data(contentsOf: main)
        let backupBytes = try Data(contentsOf: backup)

        XCTAssertThrowsError(try service.save(buffers: [edit], password: password, directory: directory,
                                              metadata: stale.metadata, expectedRevision: stale.revision)) { error in
            XCTAssertEqual(error as? VaultRevisionError, .changedOnDisk)
        }
        XCTAssertThrowsError(try service.save(buffers: [], password: password, directory: directory)) { error in
            XCTAssertEqual(error as? VaultRevisionError, .changedOnDisk)
        }
        let copy = try service.saveRecoveryCopy(buffers: [edit], password: password, metadata: XCTUnwrap(stale.metadata), in: directory)
        XCTAssertNotEqual(copy, main)
        XCTAssertEqual(try Data(contentsOf: main), externalBytes)
        XCTAssertEqual(try Data(contentsOf: backup), backupBytes)
        let copyDirectory = copy.deletingLastPathComponent()
        XCTAssertEqual(copy, service.vaultURL(in: copyDirectory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.backupURL(in: copyDirectory).path))
        XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: copyDirectory))
        XCTAssertThrowsError(try service.load(password: "Different password", mfaCode: code, directory: copyDirectory))
        let restored = try service.load(password: password, mfaCode: code, directory: copyDirectory)
        XCTAssertEqual(restored.buffers.first?.body, edit.body)
        XCTAssertEqual(restored.metadata?.mfa, stale.metadata?.mfa)
    }

    func testExternalDeletionDoesNotRecreateVault() throws {
        let directory = try temporaryDirectory()
        let service = FileVaultService()
        let saved = try service.save(buffers: [], password: password, directory: directory)
        let main = service.vaultURL(in: directory)
        try FileManager.default.removeItem(at: main)
        XCTAssertThrowsError(try service.save(buffers: [], password: password, directory: directory,
                                              metadata: saved.metadata, expectedRevision: saved.revision)) { error in
            XCTAssertEqual(error as? VaultRevisionError, .changedOnDisk)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: main.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.backupURL(in: directory).path))
    }

    func testConcurrentWritersUsingSameRevisionCanOnlyCommitOnce() async throws {
        let directory = try temporaryDirectory()
        let service = FileVaultService()
        let password = self.password
        let saved = try service.save(buffers: [], password: password, directory: directory)
        let original = try Data(contentsOf: service.vaultURL(in: directory))
        let successes = try await withThrowingTaskGroup(of: Bool.self) { group in
            for title in ["First", "Second"] {
                group.addTask {
                    let document = EditorBuffer(title: title, body: title, location: .vault)
                    do {
                        _ = try await VaultIO().save(buffers: [document], password: password, directory: directory,
                                                     metadata: saved.metadata, expectedRevision: saved.revision)
                        return true
                    } catch VaultRevisionError.changedOnDisk {
                        return false
                    }
                }
            }
            var count = 0
            for try await committed in group where committed { count += 1 }
            return count
        }
        XCTAssertEqual(successes, 1)
        XCTAssertEqual(try Data(contentsOf: service.backupURL(in: directory)), original)
    }
}
