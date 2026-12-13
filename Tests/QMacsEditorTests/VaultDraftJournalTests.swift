import Foundation
import XCTest
@testable import QMacsEditor

final class VaultDraftJournalTests: XCTestCase {
    private let password = "Synthetic7!JournalPhrase"
    private let code = "Synthetic supplemental key"

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("journal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testNewServiceCanRecoverSourceBaselineAndPolicyAfterSourceRotationOrRemoval() async throws {
        let source = try directory()
        let lease = try directory()
        let journal = lease.appendingPathComponent(VaultIO.recoveryDraftFilename)
        let io = VaultIO()
        let metadata = try await io.createMetadata(password: password, method: .securityKey, secret: "", code: "", keyCode: code)
        let savedDocument = EditorBuffer(title: "Private journal title", body: "Original private body", location: .vault)
        let initial = try await io.save(buffers: [savedDocument], password: password, directory: source, metadata: metadata)
        var edit = savedDocument
        edit.body = "Uncommitted secret text"
        let draft = VaultLockDraft(documents: [edit], savedDocuments: [savedDocument], closedIDs: [edit.id], selection: edit.id)
        try await io.writeRecoveryDraft(draft, password: password, metadata: initial.metadata, revision: initial.revision,
                                        vaultDirectory: source, to: journal)
        let first = try Data(contentsOf: journal)
        for secret in [edit.title, edit.body, savedDocument.body, password, code, source.path] {
            XCTAssertNil(first.range(of: Data(secret.utf8)))
        }
        let permissions = try FileManager.default.attributesOfItem(atPath: journal.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        let updatedPassword = "Changed7!JournalPhrase"
        _ = try await io.rotate(buffers: [savedDocument], metadata: initial.metadata, oldPassword: password,
                                newPassword: updatedPassword, directory: source, expectedRevision: initial.revision)
        let restarted = VaultIO()
        for (phrase, suppliedCode) in [(updatedPassword, code), (password, "wrong code")] {
            do {
                _ = try await restarted.readRecoveryDraft(at: journal, password: phrase, code: suppliedCode)
                XCTFail("Recovered with incorrect original credentials")
            } catch {}
        }
        let recovered = try await restarted.readRecoveryDraft(at: journal, password: password, code: code)
        XCTAssertEqual(recovered.revision, initial.revision)
        XCTAssertEqual(recovered.vaultDirectory, source.standardizedFileURL)
        XCTAssertEqual(recovered.draft.documents.first?.body, edit.body)
        XCTAssertEqual(recovered.draft.savedDocuments.first?.body, savedDocument.body)
        XCTAssertEqual(recovered.draft.closedIDs, [edit.id])
        XCTAssertEqual(recovered.draft.selection, edit.id)
        do {
            _ = try await restarted.save(buffers: recovered.draft.documents, password: password, directory: source,
                                         metadata: recovered.metadata, expectedRevision: recovered.revision)
            XCTFail("Overwrote an externally rotated vault")
        } catch VaultRevisionError.changedOnDisk {}
        try FileManager.default.removeItem(at: FileVaultService().vaultURL(in: source))
        let offline = try await restarted.readRecoveryDraft(at: journal, password: password, code: code)
        XCTAssertEqual(offline.draft.documents.first?.body, edit.body)
    }

    func testCheckpointReplacementIsPrivateAndFailedReplacementPreservesPriorBytes() async throws {
        let source = try directory()
        let lease = try directory()
        let file = lease.appendingPathComponent(VaultIO.recoveryDraftFilename)
        let io = VaultIO()
        let saved = try await io.save(buffers: [], password: password, directory: source, metadata: nil)
        var edit = EditorBuffer(title: "One", body: "First draft", location: .vault)
        func draft() -> VaultLockDraft { VaultLockDraft(documents: [edit], savedDocuments: [], closedIDs: [], selection: nil) }
        try await io.writeRecoveryDraft(draft(), password: password, metadata: saved.metadata, revision: saved.revision,
                                        vaultDirectory: source, to: file)
        edit.body = "Second draft"
        try await io.writeRecoveryDraft(draft(), password: password, metadata: saved.metadata, revision: saved.revision,
                                        vaultDirectory: source, to: file)
        let valid = try Data(contentsOf: file)
        do {
            try await io.writeRecoveryDraft(draft(), password: "Wrong passphrase", metadata: saved.metadata,
                                            revision: saved.revision, vaultDirectory: source, to: file)
            XCTFail("Replaced a valid checkpoint with mismatched credentials")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: file), valid)
        let restored = try await io.readRecoveryDraft(at: file, password: password, code: "")
        XCTAssertEqual(restored.draft.documents.first?.body, edit.body)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: lease.path), [VaultIO.recoveryDraftFilename])

        var envelope = try XCTUnwrap(try PropertyListSerialization.propertyList(from: valid, format: nil) as? [String: Any])
        var sealed = try XCTUnwrap(envelope["sealed"] as? [String: Any])
        var encrypted = try XCTUnwrap(sealed["contents"] as? Data)
        encrypted[encrypted.count - 1] ^= 0x01
        sealed["contents"] = encrypted
        envelope["sealed"] = sealed
        let damaged = try PropertyListSerialization.data(fromPropertyList: envelope, format: .binary, options: 0)
        try damaged.write(to: file)
        do {
            _ = try await io.readRecoveryDraft(at: file, password: password, code: "")
            XCTFail("Recovered tampered ciphertext")
        } catch {}
        try await io.removeRecoveryDraft(at: file)
        try await io.removeRecoveryDraft(at: file)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: lease.path).isEmpty)
    }

    func testPrivateReaderRejectsOversizeAndSymbolicLinks() throws {
        let lease = try directory()
        let file = lease.appendingPathComponent("sample")
        let link = lease.appendingPathComponent("link")
        try PrivateFileStorage.replace(Data([1, 2, 3]), at: file)
        XCTAssertThrowsError(try PrivateFileStorage.read(at: file, maxBytes: 2))
        XCTAssertEqual(try PrivateFileStorage.read(at: file, maxBytes: 3), Data([1, 2, 3]))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try PrivateFileStorage.read(at: link, maxBytes: 3))
    }
}
