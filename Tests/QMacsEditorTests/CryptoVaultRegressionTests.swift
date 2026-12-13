import Foundation
import XCTest
@testable import QMacsEditor

final class CryptoVaultRegressionTests: XCTestCase {
    private let password = "Synthetic7!VaultPhrase#2026"
    private let replacementPassword = "Replacement8!VaultPhrase#2026"

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("qmacs-vault-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue
    }

    private func assertMigrationRequired(_ action: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        do {
            try action()
            XCTFail("Expected explicit migration to be required", file: file, line: line)
        } catch VaultFormatError.migrationRequired {
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    func testUTF8BridgePreservesNULAndUnicode() throws {
        let text = "before\u{0}po to: šifruota 🔐"
        let envelope = try QMacsCoreBridge.encrypt(plaintext: text, password: password)
        XCTAssertEqual(try QMacsCoreBridge.decrypt(envelope: envelope, password: password), text)
    }

    func testAllPasswordBridgeEntriesRejectNUL() {
        let invalid = "x\u{0}Long7!IgnoredSuffix"
        XCTAssertThrowsError(try QMacsCoreBridge.encrypt(plaintext: "text", password: invalid))
        XCTAssertThrowsError(try QMacsCoreBridge.decrypt(envelope: "invalid", password: invalid))
        XCTAssertThrowsError(try QMacsCoreBridge.createPasswordVerifier(password: invalid))
        XCTAssertThrowsError(try QMacsCoreBridge.verifyPassword(verifier: "invalid", password: invalid))
        XCTAssertThrowsError(try QMacsCoreBridge.encryptMFASecret("SECRET", password: invalid))
        XCTAssertThrowsError(try QMacsCoreBridge.decryptMFASecret(envelope: "invalid", password: invalid))
        XCTAssertThrowsError(try QMacsCoreBridge.createPasswordVerifier(password: ""))
        XCTAssertThrowsError(try QMacsCoreBridge.createPasswordVerifier(password: String(repeating: "x", count: 4097)))
    }

    func testVersionTwoRoundtripUsesPrivatePermissions() throws {
        try withDirectory { root in
            let directory = root.appendingPathComponent("private-vault", isDirectory: true)
            let service = FileVaultService()
            let buffer = EditorBuffer(title: "Synthetic", body: "A\u{0}B – lietuviškai 🔐", location: .vault)
            let legacy = VaultMetadata.create(passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password))
            let saved = try service.save(buffers: [buffer], password: password, directory: directory, metadata: legacy)
            XCTAssertEqual(saved.metadata.version, VaultMetadata.currentVersion)
            let loaded = try service.load(password: password, mfaCode: "", directory: directory)
            XCTAssertEqual(loaded.buffers.first?.body, buffer.body)
            XCTAssertEqual(loaded.metadata?.version, VaultMetadata.currentVersion)
            XCTAssertEqual(try permissions(of: service.vaultURL(in: directory)), 0o600)
            XCTAssertEqual(try permissions(of: directory), 0o700)
        }
    }

    func testVaultAndBackupStayPrivateWithoutChangingSelectedFolderPermissions() throws {
        try withDirectory { directory in
            try FileManager.default.setAttributes([.posixPermissions: 0o750], ofItemAtPath: directory.path)
            let service = FileVaultService()
            let saved = try service.save(buffers: [], password: password, directory: directory)
            XCTAssertEqual(try permissions(of: directory), 0o750)
            XCTAssertEqual(try permissions(of: service.vaultURL(in: directory)), 0o600)

            try service.save(buffers: [], password: password, directory: directory, metadata: saved.metadata, expectedRevision: saved.revision)
            XCTAssertEqual(try permissions(of: directory), 0o750)
            XCTAssertEqual(try permissions(of: service.vaultURL(in: directory)), 0o600)
            XCTAssertEqual(try permissions(of: service.backupURL(in: directory)), 0o600)
        }
    }

    func testMismatchedSavePreservesExistingVault() throws {
        try withDirectory { directory in
            let service = FileVaultService()
            let buffer = EditorBuffer(title: "Synthetic", body: "Original payload", location: .vault)
            let saved = try service.save(buffers: [buffer], password: password, directory: directory)
            let originalData = try Data(contentsOf: service.vaultURL(in: directory))
            XCTAssertThrowsError(try service.save(buffers: [], password: replacementPassword, directory: directory, metadata: saved.metadata, expectedRevision: saved.revision))
            XCTAssertEqual(try Data(contentsOf: service.vaultURL(in: directory)), originalData)
            XCTAssertFalse(FileManager.default.fileExists(atPath: service.backupURL(in: directory).path))
            XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: directory).buffers.first?.body, buffer.body)
        }
    }

    func testGateMetadataRemovalChangeAndDowngradeFailClosed() throws {
        try withDirectory { directory in
            let service = FileVaultService()
            let secretEnvelope = try QMacsCoreBridge.encryptMFASecret("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", password: password)
            let metadata = VaultMetadata.create(
                passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password),
                mfa: .totp(secretEnvelope: secretEnvelope)
            )
            try service.save(buffers: [EditorBuffer(title: "Synthetic", body: "Protected")], password: password, directory: directory, metadata: metadata)
            let url = service.vaultURL(in: directory)
            let original = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
            let originalMetadata = original["metadata"] as! [String: Any]
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory))

            var removed = original
            var removedMetadata = originalMetadata
            removedMetadata.removeValue(forKey: "mfa")
            removed["metadata"] = removedMetadata
            try JSONSerialization.data(withJSONObject: removed).write(to: url)
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory))
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory, allowLegacyMigration: true))

            var changed = original
            var changedMetadata = originalMetadata
            var changedGate = changedMetadata["mfa"] as! [String: Any]
            changedGate["method"] = "none"
            changedGate.removeValue(forKey: "totpSecretEnvelope")
            changedMetadata["mfa"] = changedGate
            changed["metadata"] = changedMetadata
            try JSONSerialization.data(withJSONObject: changed).write(to: url)
            do {
                _ = try service.load(password: password, mfaCode: "", directory: directory)
                XCTFail("Tampered gate metadata was accepted")
            } catch VaultFormatError.metadataMismatch {
            }

            var downgraded = original
            var downgradedMetadata = originalMetadata
            downgraded["version"] = 1
            downgradedMetadata["version"] = 1
            downgraded["metadata"] = downgradedMetadata
            try JSONSerialization.data(withJSONObject: downgraded).write(to: url)
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory, allowLegacyMigration: true))

            let rawEnvelope = original["payloadEnvelope"] as! String
            try Data(rawEnvelope.utf8).write(to: url)
            assertMigrationRequired { _ = try service.load(password: password, mfaCode: "", directory: directory) }
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory, allowLegacyMigration: true))
        }
    }

    func testUnsupportedVaultVersionIsRejected() throws {
        try withDirectory { directory in
            let service = FileVaultService()
            let legacy = VaultMetadata.create(passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password))
            try service.save(buffers: [], password: password, directory: directory, metadata: legacy)
            let url = service.vaultURL(in: directory)
            var object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
            object["version"] = 99
            try JSONSerialization.data(withJSONObject: object).write(to: url)
            XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory))
            XCTAssertNil(service.readMetadata(directory: directory))
        }
    }

    func testRawLegacyImportIsExplicitAndKeepsEncryptedBackup() throws {
        try withDirectory { directory in
            let service = FileVaultService()
            let buffers = [EditorBuffer(title: "Legacy", body: "Preserve me", location: .vault)]
            let plaintext = String(data: try encode(buffers), encoding: .utf8)!
            let envelope = try QMacsCoreBridge.encrypt(plaintext: plaintext, password: password)
            let legacyData = Data(envelope.utf8)
            try legacyData.write(to: service.vaultURL(in: directory))
            assertMigrationRequired { _ = try service.load(password: password, mfaCode: "", directory: directory) }
            let imported = try service.load(password: password, mfaCode: "", directory: directory, allowLegacyMigration: true)
            XCTAssertNil(imported.metadata)
            try service.save(buffers: imported.buffers, password: password, directory: directory, metadata: imported.metadata, expectedRevision: imported.revision)
            XCTAssertEqual(try Data(contentsOf: service.backupURL(in: directory)), legacyData)
            let backupAttributes = try FileManager.default.attributesOfItem(atPath: service.backupURL(in: directory).path)
            XCTAssertEqual((backupAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: directory).buffers.first?.body, "Preserve me")
        }
    }

    func testVersionOneMissingGatePolicyRequiresExplicitImport() throws {
        try withDirectory { directory in
            let service = FileVaultService()
            var metadata = VaultMetadata.create(passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password))
            metadata.version = 1
            let buffers = [EditorBuffer(title: "Legacy v1", body: "Preserve v1")]
            let plaintext = String(data: try encode(buffers), encoding: .utf8)!
            let envelope = try QMacsCoreBridge.encrypt(plaintext: plaintext, password: password)
            let file = VaultFile(version: 1, metadata: metadata, payloadEnvelope: envelope)
            var object = try JSONSerialization.jsonObject(with: encode(file)) as! [String: Any]
            var publicMetadata = object["metadata"] as! [String: Any]
            publicMetadata.removeValue(forKey: "mfa")
            object["metadata"] = publicMetadata
            let oldData = try JSONSerialization.data(withJSONObject: object)
            try oldData.write(to: service.vaultURL(in: directory))
            assertMigrationRequired { _ = try service.load(password: password, mfaCode: "", directory: directory) }
            let loaded = try service.load(password: password, mfaCode: "", directory: directory, allowLegacyMigration: true)
            XCTAssertEqual(loaded.metadata?.requiresExplicitMigration, true)
            try service.save(buffers: loaded.buffers, password: password, directory: directory, metadata: loaded.metadata, expectedRevision: loaded.revision)
            XCTAssertEqual(try Data(contentsOf: service.backupURL(in: directory)), oldData)
            XCTAssertEqual(try service.load(password: password, mfaCode: "", directory: directory).metadata?.version, 2)
        }
    }
}
