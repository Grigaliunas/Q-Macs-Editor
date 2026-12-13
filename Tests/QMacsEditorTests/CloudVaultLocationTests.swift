import Foundation
import XCTest
@testable import QMacsEditor

final class CloudVaultLocationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func resolver(online: Bool = true, inventory: @escaping @Sendable (URL) async throws -> Bool) -> MacCloudVaultResolver {
        let folder = CloudVaultDocuments.Folder(directory: directory, identity: "test-account")
        return MacCloudVaultResolver(cloudFolder: { folder }, networkAvailable: { online }, cloudInventory: inventory)
    }

    func testOnlySuccessfulCloudInventoryCanIndicateEmptyFolder() async throws {
        let resolver = resolver { target in
            XCTAssertEqual(target.lastPathComponent, "vault.qmacs")
            return false
        }
        let location = try await resolver.resolve()
        XCTAssertFalse(location.vaultExists)
        XCTAssertEqual(location.accountID, "test-account")
        XCTAssertEqual(location.directory, directory)

        do {
            _ = try await self.resolver(online: false) { _ in XCTFail("No network"); return false }.resolve()
            XCTFail("An empty cache while offline must not allow creation")
        } catch CloudVaultAccessError.inventoryUnavailable {}
        do {
            _ = try await self.resolver { _ in true }.resolve()
            XCTFail("Remote-only file must download")
        } catch CloudVaultAccessError.downloading {}
    }

    func testMaterializedFileDiscoveredDuringInitialGatherAndAvailableOffline() async throws {
        let resolver = resolver { url in
            try Data([1]).write(to: url)
            return true
        }
        let first = try await resolver.resolve()
        XCTAssertTrue(first.vaultExists)
        let offline = self.resolver(online: false) { _ in XCTFail("Already cached"); return false }
        let cached = try await offline.resolve()
        XCTAssertEqual(first, cached)
    }

    func testCreationAndUpdateRespectAccountCheckAndPlaceholder() async throws {
        let service = FileVaultService()
        let marker = directory.appendingPathComponent(".vault.qmacs.icloud")
        try Data().write(to: marker)
        let password = "Synthetic7!RevisionPhrase"
        do {
            _ = try await resolver { _ in XCTFail("Cached placeholder"); return false }.resolve()
            XCTFail("Treating a placeholder as an empty vault risks overwrite")
        } catch CloudVaultAccessError.downloading {}
        XCTAssertThrowsError(try service.save(buffers: [], password: password, directory: directory))
        XCTAssertFalse(service.exists(in: directory))
        try FileManager.default.removeItem(at: marker)
        let original = try service.save(buffers: [], password: password, directory: directory)
        let originalBytes = try Data(contentsOf: service.vaultURL(in: directory))
        let wrongAccount = CloudVaultLocation(directory: directory, accountID: "previous-account", vaultExists: true)
        let guardAccount = resolver { _ in false }.accountCheck(for: wrongAccount)
        XCTAssertThrowsError(try service.save(buffers: [], password: password, directory: directory, metadata: original.metadata,
                                              expectedRevision: original.revision, validateLocation: guardAccount))
        XCTAssertThrowsError(try service.load(password: password, mfaCode: "", directory: directory, validateLocation: guardAccount))
        XCTAssertEqual(try Data(contentsOf: service.vaultURL(in: directory)), originalBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: service.backupURL(in: directory).path))
    }
}
