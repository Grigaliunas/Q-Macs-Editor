import Foundation
import XCTest
@testable import QmacsMobile

final class StorageTests: XCTestCase {
    private var folder: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "org.qgpl.qmacs.storage-tests." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
    }

    private func cloudStorage(identity: String = "test-account", online: Bool = true,
                              inventory: @escaping @Sendable (URL) async throws -> Bool = { _ in false }) -> MobileVaultStorage {
        let directory = folder.appendingPathComponent("Cloud", isDirectory: true)
        return MobileVaultStorage(defaults: defaults, networkAvailable: { online }, cloudInventory: inventory) {
            MobileVaultStorage.CloudFolder(directory: directory, identity: identity)
        }
    }

    func testFreshInstallUsesICloudAndSavesInSelectedContainer() async throws {
        let store = cloudStorage()
        let provider = await store.provider()
        XCTAssertEqual(provider, .iCloud)
        let empty = try await store.read()
        XCTAssertNil(empty.data)
        let saved = try await store.write(Data("ciphertext".utf8), replacing: empty)
        let reopened = try await cloudStorage().read()
        XCTAssertEqual(reopened.data, saved.data)
        XCTAssertEqual(reopened.locationID, empty.locationID)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Cloud/vault.qmacs")), saved.data)
    }

    func testOfflineMissingCloudVaultCannotReplaceUnseenCloudData() async throws {
        let offline = cloudStorage(online: false)
        do {
            _ = try await offline.read()
            XCTFail("An empty local iCloud cache does not mean the user has no remote vault.")
        } catch MobileVaultStorageError.cloudInventoryUnavailable {}
        let available = cloudStorage()
        let newVault = try await available.read()
        do {
            _ = try await offline.write(Data([1]), replacing: newVault)
            XCTFail("The device lost its internet connection before creating the vault.")
        } catch MobileVaultStorageError.cloudInventoryUnavailable {}
        _ = try await available.write(Data([2]), replacing: newVault)
        let cached = try await offline.read()
        XCTAssertEqual(cached.data, Data([2]))
    }

    func testUnavailableICloudDoesNotSelectOrCreateALocalVault() async throws {
        let store = MobileVaultStorage(defaults: defaults, cloudFolder: { throw MobileVaultStorageError.iCloudUnavailable })
        do {
            _ = try await store.read()
            XCTFail("Expected iCloud to be unavailable.")
        } catch MobileVaultStorageError.iCloudUnavailable {}
        let provider = await store.provider()
        XCTAssertEqual(provider, .iCloud)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testRemoteMetadataWithoutALocalFilePreventsVaultCreation() async throws {
        let empty = try await cloudStorage().read()
        let remoteOnly = cloudStorage { url in
            XCTAssertEqual(url.lastPathComponent, "vault.qmacs")
            return true
        }
        do {
            _ = try await remoteOnly.read()
            XCTFail("An existing remote vault must download before it can be opened.")
        } catch MobileVaultStorageError.downloading {}
        do {
            _ = try await remoteOnly.write(Data([1]), replacing: empty)
            XCTFail("A vault created on another device is already listed in iCloud.")
        } catch MobileVaultStorageError.fileChanged {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Cloud/vault.qmacs").path))
    }

    func testIncompleteCloudInventoryPreventsCreationEvenWhenOnline() async throws {
        let empty = try await cloudStorage().read()
        let unavailable = cloudStorage { _ in throw MobileVaultStorageError.cloudInventoryUnavailable }
        do {
            _ = try await unavailable.read()
            XCTFail("An incomplete inventory must not be interpreted as empty.")
        } catch MobileVaultStorageError.cloudInventoryUnavailable {}
        do {
            _ = try await unavailable.write(Data([1]), replacing: empty)
            XCTFail("Cloud inventory must also be checked immediately before creation.")
        } catch MobileVaultStorageError.cloudInventoryUnavailable {}
    }

    func testMaterializedVaultIsRereadAfterInitialMetadataGathering() async throws {
        let remote = Data([0x71, 0x6d])
        let store = cloudStorage { url in
            try remote.write(to: url)
            return false
        }
        let snapshot = try await store.read()
        XCTAssertEqual(snapshot.data, remote)
    }

    func testConflictingWritesKeepNewerFileForCreationAndEdits() async throws {
        let store = cloudStorage()
        let otherDevice = cloudStorage()
        let base = try await store.read()
        let otherBase = try await otherDevice.read()
        let local = try await store.write(Data([1]), replacing: base)
        do {
            _ = try await otherDevice.write(Data([2]), replacing: otherBase)
            XCTFail("A new vault appeared after the initial read.")
        } catch MobileVaultStorageError.fileChanged {}
        let other = try await otherDevice.read()
        _ = try await otherDevice.write(Data([3]), replacing: other)
        do {
            _ = try await store.write(Data([4]), replacing: local)
            XCTFail("The other device changed the file.")
        } catch MobileVaultStorageError.fileChanged {}
        let result = try await store.read()
        XCTAssertEqual(result.data, Data([3]))
    }

    func testCloudAccountSwitchRejectsWritesEvenForIdenticalData() async throws {
        let store = cloudStorage()
        let first = try await store.read()
        let other = cloudStorage(identity: "another-account")
        do {
            _ = try await other.write(Data([1]), replacing: first)
            XCTFail("A snapshot must stay attached to its iCloud account.")
        } catch MobileVaultStorageError.locationChanged {}
    }

    func testExternalFolderSelectionPersistsAndRejectsPriorLocationSnapshot() async throws {
        let store = cloudStorage()
        let cloud = try await store.read()
        for provider in [MobileVaultProvider.googleDrive, .dropbox, .git, .other] {
            let directory = folder.appendingPathComponent(provider.rawValue, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await store.select(provider, url: directory, isDirectory: true)
            do {
                _ = try await store.write(Data([7]), replacing: cloud)
                XCTFail("A previous location must not be overwritten.")
            } catch MobileVaultStorageError.locationChanged {}
            let base = try await store.read()
            _ = try await store.write(Data([42]), replacing: base)
            let reopened = cloudStorage()
            let persistedProvider = await reopened.provider()
            let persisted = try await reopened.read()
            XCTAssertEqual(persistedProvider, provider)
            XCTAssertEqual(persisted.locationID, base.locationID)
            XCTAssertEqual(persisted.data, Data([42]))
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("vault.qmacs")), Data([42]))
        }
    }

    func testSelectingExistingFileUsesExactFilename() async throws {
        let url = folder.appendingPathComponent("Research.qmacs")
        try Data([1]).write(to: url)
        let store = cloudStorage()
        try await store.select(.dropbox, url: url, isDirectory: false)
        let first = try await store.read()
        XCTAssertEqual(first.data, Data([1]))
        _ = try await store.write(Data([2]), replacing: first)
        let reopened = cloudStorage()
        let again = try await reopened.read()
        XCTAssertEqual(again.data, Data([2]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("vault.qmacs").path))
    }

    func testReadAcceptsLargestImageAndRejectsAnExtraByte() async throws {
        let url = folder.appendingPathComponent("vault.qmacs")
        try Data().write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        let limit = UInt64(32 * 1024 * 1024)
        try handle.truncate(atOffset: limit)
        let store = cloudStorage()
        try await store.select(.other, url: folder, isDirectory: true)
        let largest = try await store.read()
        XCTAssertEqual(largest.data?.count, Int(limit))
        try handle.truncate(atOffset: limit + 1)
        do {
            _ = try await store.read()
            XCTFail("An image larger than 32 MiB was accepted.")
        } catch VaultFormatError.oversizedFile { }
    }

    func testRejectedFileSelectionKeepsOriginalLocation() async throws {
        let store = cloudStorage()
        let url = folder.appendingPathComponent("unrelated.txt")
        try Data([4]).write(to: url)
        do {
            try await store.select(.other, url: url, isDirectory: false)
            XCTFail("Expected a vault filename.")
        } catch MobileVaultStorageError.invalidSelection {}
        let provider = await store.provider()
        XCTAssertEqual(provider, .iCloud)
        XCTAssertEqual(try Data(contentsOf: url), Data([4]))
    }
}
