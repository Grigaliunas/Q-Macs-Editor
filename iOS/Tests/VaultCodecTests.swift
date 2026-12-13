import Foundation
import XCTest
@testable import QmacsMobile

final class VaultCodecTests: XCTestCase {
    // The test fixture was created with the macOS FileVaultService and synthetic credentials.
    private let password = "Cedar#Meadow-Strong-48"
    private let code = "test-static-factor-519"

    private func desktopFixture() throws -> Data {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "mac-v2-fixture", withExtension: "qmacs"))
        return try Data(contentsOf: url)
    }

    func testDesktopVaultCanBeEditedOnMobileAndReadByDesktop() async throws {
        let codec = MobileVaultCodec()
        var vault = try await codec.open(desktopFixture(), password: password, code: code)
        let note = try XCTUnwrap(vault.buffers.first)
        XCTAssertEqual(note.id, "desktop-fixture")
        XCTAssertEqual(note.kind, .lisp)
        XCTAssertEqual(note.tags, ["desktop", "test"])
        XCTAssertEqual(vault.metadata.mfa.method, .securityKey)
        vault.buffers[0].body = "Edited on iPhone"
        let archive = try await codec.seal(vault, password: password)
        XCTAssertNil(vault.metadata.imageSizeMiB)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(VaultFile.self, from: archive).version, 2)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let desktop = FileVaultService()
        try archive.write(to: desktop.vaultURL(in: directory))
        let restored = try desktop.load(password: password, mfaCode: code, directory: directory)
        XCTAssertEqual(restored.buffers.first?.body, "Edited on iPhone")
        XCTAssertEqual(restored.metadata?.passwordVerifier, vault.metadata.passwordVerifier)
        XCTAssertEqual(restored.metadata?.mfa, vault.metadata.mfa)
        let snapshot = try XCTUnwrap(restored.buffers.first?.encryptedSnapshot)
        XCTAssertEqual(snapshot, note.encryptedSnapshot)
        XCTAssertEqual(try QMacsCoreBridge.decrypt(envelope: snapshot, password: password), "Historical text")
    }

    func testDesktopMFAIsRequiredAndTamperedMetadataIsRejected() async throws {
        let archive = try desktopFixture()
        let codec = MobileVaultCodec()
        do {
            _ = try await codec.open(archive, password: password)
            XCTFail("An MFA-protected archive unlocked without a code.")
        } catch VaultMFAAccessError.codeRequired { }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var outer = try decoder.decode(VaultFile.self, from: archive)
        outer.metadata.mfa = .none
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let altered = try encoder.encode(outer)
        do {
            _ = try await codec.open(altered, password: password)
            XCTFail("Changing the unlock policy succeeded.")
        } catch VaultFormatError.metadataMismatch { }
    }

    func testNewMobileVaultRoundTripsUnicodeWithNoPlaintextDocumentData() async throws {
        let codec = MobileVaultCodec()
        var vault = try await codec.create(password: password, imageSizeMiB: VaultMetadata.defaultImageSizeMiB)
        vault.buffers.append(EditorBuffer(title: "Private title", body: "Tekstas 🗝️", location: .vault))
        let archive = try await codec.seal(vault, password: password)
        XCTAssertEqual(archive.count, 4 * 1024 * 1024)
        for plaintext in [password, vault.metadata.passwordVerifier, "Private title", "Tekstas"] {
            XCTAssertNil(archive.range(of: Data(plaintext.utf8)))
        }
        let restored = try await codec.open(archive, password: password)
        XCTAssertEqual(restored.metadata.imageSizeMiB, 4)
        XCTAssertEqual(restored.buffers.first?.body, "Tekstas 🗝️")
        XCTAssertEqual(restored.buffers.first?.location, .vault)
        do {
            _ = try await codec.open(archive, password: "A-different-key")
            XCTFail("The wrong password opened the vault.")
        } catch is QMacsCoreError { }
    }

    func testDesktopImageRequiresCodeAndMobileSavePreservesSizeAndPolicy() async throws {
        let desktop = FileVaultService()
        let legacy = try desktop.decodeVault(desktopFixture(), password: password, mfaCode: code)
        var metadata = try XCTUnwrap(legacy.metadata)
        metadata.imageSizeMiB = 2
        let image = try desktop.encodeVault(buffers: legacy.buffers, password: password, metadata: metadata).data
        let codec = MobileVaultCodec()
        do {
            _ = try await codec.open(image, password: password)
            XCTFail("An image with a supplemental code opened without one.")
        } catch VaultMFAAccessError.codeRequired { }
        var opened = try await codec.open(image, password: password, code: code)
        opened.buffers[0].body = "Mobile update"
        let updated = try await codec.seal(opened, password: password)
        XCTAssertEqual(updated.count, 2 * 1024 * 1024)
        let reopened = try desktop.decodeVault(updated, password: password, mfaCode: code)
        XCTAssertEqual(reopened.metadata?.imageSizeMiB, 2)
        XCTAssertEqual(reopened.metadata?.mfa, metadata.mfa)
        XCTAssertEqual(reopened.buffers.first?.body, "Mobile update")
        let draft = await codec.protectDraft(opened, password: password)
        guard case .sealed = draft else { return XCTFail("Could not encrypt the locked draft.") }
        do {
            _ = try await codec.unlockDraft(draft, password: password, code: "")
            XCTFail("A locked image draft opened without its supplemental code.")
        } catch VaultMFAAccessError.codeRequired { }
        let resumed = try await codec.unlockDraft(draft, password: password, code: code)
        XCTAssertEqual(resumed.metadata.imageSizeMiB, 2)
        XCTAssertEqual(resumed.buffers.first?.body, "Mobile update")
        var tampered = updated
        tampered[tampered.count - 1] ^= 0x80
        do {
            _ = try await codec.open(tampered, password: password, code: code)
            XCTFail("A modified image opened.")
        } catch { }
    }

    func testUntrustedLegacyVaultRequiresExplicitDesktopMigration() async throws {
        let envelope = try QMacsCoreBridge.encrypt(plaintext: "[]", password: password)
        do {
            _ = try await MobileVaultCodec().open(Data(envelope.utf8), password: password)
            XCTFail("A legacy envelope bypassed migration.")
        } catch VaultFormatError.migrationRequired { }
    }
}
