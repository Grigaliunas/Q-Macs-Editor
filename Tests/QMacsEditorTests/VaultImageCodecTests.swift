import CryptoKit
import Foundation
import XCTest
@testable import QMacsEditor

final class VaultImageCodecTests: XCTestCase {
    private let password = "Synthetic7!ImagePhrase#2026"
    private let service = FileVaultService()
    private let mib = FileVaultService.bytesPerMiB

    private func imageMetadata(size: Int = 1) throws -> VaultMetadata {
        var metadata = VaultMetadata.create(passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password))
        metadata.imageSizeMiB = size
        return metadata
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pqc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testFreshKeysOnEverySealAndTamperedPaddingCannotBeOpenedAsLegacy() throws {
        let metadata = try imageMetadata()
        let note = EditorBuffer(title: "Private title", body: "Privatu\u{0}🔐", location: .vault)
        let first = try service.encodeVault(buffers: [note], password: password, metadata: metadata).data
        let next = try service.encodeVault(buffers: [note], password: password, metadata: metadata).data
        XCTAssertEqual(first.count, mib)
        XCTAssertEqual(first.prefix(8), Data("QMACSIV3".utf8))
        XCTAssertNotEqual(first[76..<1644], next[76..<1644])
        XCTAssertNotEqual(first.suffix(256), next.suffix(256))
        for value in [note.title, note.body, password, metadata.passwordVerifier, "imageSizeMiB", "passwordVerifier"] {
            XCTAssertNil(first.range(of: Data(value.utf8)))
        }
        let decoded = try service.decodeVault(first, password: password, mfaCode: "")
        XCTAssertEqual(decoded.buffers.first?.body, note.body)
        for offset in [0, 10, 76, 1644, 1724, first.count - 17, first.count - 1] {
            var damaged = first
            damaged[offset] ^= 1
            XCTAssertThrowsError(try service.decodeVault(damaged, password: password, mfaCode: "", allowLegacyMigration: true))
        }
        XCTAssertThrowsError(try service.decodeVault(first.dropLast(), password: password, mfaCode: ""))
        XCTAssertThrowsError(try service.decodeVault(first + first, password: password, mfaCode: ""))
    }

    func testLargeImageExceedsHistoricalStringLimitAndRejectsIncorrectInternalCapacity() throws {
        let note = EditorBuffer(title: "Large", body: String(repeating: "a", count: 16 * mib + 1), location: .vault)
        let metadata = try imageMetadata(size: 32)
        let image = try service.encodeVault(buffers: [note], password: password, metadata: metadata).data
        XCTAssertEqual(image.count, 32 * mib)
        let opened = try service.decodeVault(image, password: password, mfaCode: "")
        XCTAssertEqual(opened.buffers.first?.body.utf8.count, note.body.utf8.count)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(VaultPayload(buffers: [], metadata: metadata))
        let wrongSize = try QMacsCoreBridge.sealImage(data, password: password, byteCount: mib)
        XCTAssertThrowsError(try service.decodeVault(wrongSize, password: password, mfaCode: "")) { error in
            XCTAssertEqual(error as? VaultFormatError, .metadataMismatch)
        }
        let legacy = VaultFile.create(metadata: metadata, payloadEnvelope: "no legacy fallback")
        XCTAssertThrowsError(try legacy.validate())
    }

    func testPasswordRotationPreservesImageAndRefusesResizeDowngradeAndDuplicateIDs() async throws {
        let folder = try directory()
        let credentials = "Replacement8!ImagePhrase#2026"
        let doc = EditorBuffer(title: "First", body: "original", location: .vault)
        let initial = try service.save(buffers: [doc], password: password, directory: folder, metadata: imageMetadata())
        let rotated = try await VaultIO().rotate(buffers: [doc], metadata: initial.metadata, oldPassword: password,
                                                 newPassword: credentials, directory: folder, expectedRevision: initial.revision)
        let url = service.vaultURL(in: folder)
        let backupURL = service.backupURL(in: folder)
        let current = try Data(contentsOf: url)
        let backup = try Data(contentsOf: backupURL)
        XCTAssertEqual(current.count, mib)
        XCTAssertEqual(backup.count, mib)
        XCTAssertNil(service.readMetadata(directory: folder))
        XCTAssertThrowsError(try service.decodeVault(current, password: password, mfaCode: ""))
        XCTAssertEqual(try service.decodeVault(backup, password: password, mfaCode: "").buffers.first?.body, doc.body)
        XCTAssertEqual(try service.decodeVault(current, password: credentials, mfaCode: "").metadata?.rotationCount, 1)
        for size: Int? in [0, 2, 3, 64, nil] {
            var altered = rotated.metadata
            altered.imageSizeMiB = size
            XCTAssertThrowsError(try service.save(buffers: [], password: credentials, directory: folder, metadata: altered,
                                                  expectedRevision: rotated.revision))
        }
        XCTAssertThrowsError(try service.save(buffers: [doc, doc], password: credentials, directory: folder,
                                              metadata: rotated.metadata, expectedRevision: rotated.revision))
        XCTAssertEqual(try Data(contentsOf: url), current)
        XCTAssertEqual(try Data(contentsOf: backupURL), backup)
    }

    func testDraftKeyIsDomainSeparatedAndPreviousJournalsStillOpen() throws {
        let text = Data("Synthetic draft".utf8)
        let sealed = try SealedVaultDraft(text, password: password, purpose: .recoveryJournal)
        let plist = try PropertyListEncoder().encode(sealed)
        let record = try XCTUnwrap(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Data])
        let wrapped = try XCTUnwrap(record["pqcKey"])
        XCTAssertTrue(wrapped.starts(with: Data("QMACSDK3".utf8)))
        XCTAssertThrowsError(try service.decodeVault(wrapped, password: password, mfaCode: ""))
        XCTAssertThrowsError(try sealed.open(password: password, purpose: .lockedSession))

        let key = SymmetricKey(size: .bits256)
        let encoded = key.withUnsafeBytes { Data($0).base64EncodedString() }
        let envelope = try QMacsCoreBridge.encrypt(plaintext: encoded, password: password)
        let aad = Data(SealedVaultDraft.Purpose.recoveryJournal.rawValue.utf8)
        let contents = try XCTUnwrap(try AES.GCM.seal(text, using: key, authenticating: aad).combined)
        let old = try PropertyListSerialization.data(fromPropertyList: ["keyEnvelope": envelope, "contents": contents],
                                                     format: .binary, options: 0)
        let draft = try PropertyListDecoder().decode(SealedVaultDraft.self, from: old)
        XCTAssertEqual(try draft.open(password: password, purpose: .recoveryJournal), text)
    }
}
