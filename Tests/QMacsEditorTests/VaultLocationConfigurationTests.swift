import Foundation
import XCTest
@testable import QMacsEditor

final class VaultLocationConfigurationTests: XCTestCase {
    private final class UnwritableDefaults: UserDefaults {
        override func synchronize() -> Bool { false }
    }

    private var root: URL!
    private var legacy: URL!
    private var service: ConfigurationService!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        legacy = root.appendingPathComponent("old-vault", isDirectory: true)
        suite = "org.qgpl.qmacs.test." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        service = ConfigurationService(directory: root.appendingPathComponent("config", isDirectory: true),
                                       bootstrapDefaults: defaults, legacyVaultDirectory: legacy)
        try FileManager.default.createDirectory(at: service.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }

    private func writeLegacyConfiguration(folder: URL, bookmark: Data? = nil) throws {
        var old = WorkspaceConfiguration()
        old.vaultDirectory = folder.path
        old.vaultBookmark = bookmark
        let encoded = try JSONEncoder().encode(old)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "vaultLocationMode")
        try JSONSerialization.data(withJSONObject: json).write(to: service.fileURL)
    }

    func testFreshAndUnusedLegacyDefaultChooseICloud() throws {
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .iCloud)
        try writeLegacyConfiguration(folder: legacy)
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .iCloud)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        let saved = try JSONDecoder().decode(WorkspaceConfiguration.self, from: Data(contentsOf: service.fileURL))
        XCTAssertFalse(saved.needsVaultLocationMigration)
        XCTAssertEqual(saved.vaultLocationMode, .iCloud)
    }

    func testExistingLocalVaultBackupOrRecoveryPreservesLegacyDefault() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        let serviceFiles = FileVaultService()
        let recovery = legacy.appendingPathComponent("Qmacs-Recovery-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: recovery, withIntermediateDirectories: false)
        for file in [serviceFiles.vaultURL(in: legacy), serviceFiles.backupURL(in: legacy),
                     serviceFiles.vaultURL(in: recovery)] {
            try writeLegacyConfiguration(folder: legacy)
            let original = Data("existing vault evidence".utf8)
            try original.write(to: file)
            let settings = try service.load(legacyDefaults: defaults)
            XCTAssertEqual(settings.vaultLocationMode, .manual)
            XCTAssertEqual(settings.vaultDirectory, legacy.path)
            XCTAssertEqual(try Data(contentsOf: file), original)
            try fm.removeItem(at: file)
            // After a successful migration the selection survives a temporarily missing file.
            XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .manual)
        }
    }

    func testLegacyCustomPathAndUnresolvedBookmarkRemainManual() throws {
        let custom = root.appendingPathComponent("external-volume", isDirectory: true)
        try writeLegacyConfiguration(folder: custom)
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .manual)
        let oldBookmark = Data([0, 1, 2])
        try writeLegacyConfiguration(folder: legacy, bookmark: oldBookmark)
        let withBookmark = try service.load(legacyDefaults: defaults)
        XCTAssertEqual(withBookmark.vaultLocationMode, .manual)
        XCTAssertEqual(withBookmark.vaultBookmark, oldBookmark)
    }

    func testLegacyDefaultsAndProgrammaticDirectoryChoice() throws {
        let selected = root.appendingPathComponent("my-folder", isDirectory: true)
        defaults.set(selected.path, forKey: "qmacs.vault.directory")
        let restored = try service.load(legacyDefaults: defaults)
        XCTAssertEqual(restored.vaultDirectory, selected.path)
        XCTAssertEqual(restored.vaultLocationMode, .manual)

        var edited = WorkspaceConfiguration()
        edited.vaultDirectory = selected.path
        try service.save(edited)
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .manual)
        edited.vaultLocationMode = .iCloud
        try service.saveVaultSelection(edited, defaults: defaults)
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .iCloud)
    }

    func testPendingSandboxSelectionMergesWhenConfigurationBecomesAccessible() throws {
        var previous = try service.load(legacyDefaults: defaults)
        previous.autoLockMinutes = 23
        try service.save(previous)
        let fm = FileManager.default
        let withheld = root.appendingPathComponent("withheld-config", isDirectory: true)
        try fm.moveItem(at: service.directory, to: withheld)
        // A non-directory at this path simulates a temporarily inaccessible configuration.
        // This is deterministic even when a test runs with elevated filesystem privileges.
        try Data().write(to: URL(fileURLWithPath: service.directory.path, isDirectory: false))
        var selected = WorkspaceConfiguration()
        selected.vaultDirectory = root.appendingPathComponent("manual").path
        selected.vaultBookmark = Data([7, 8])
        try service.saveVaultSelection(selected, defaults: defaults)
        let reopened = ConfigurationService(directory: service.directory, bootstrapDefaults: defaults, legacyVaultDirectory: legacy)
        XCTAssertEqual(reopened.initialConfiguration(legacyDefaults: defaults).vaultBookmark, selected.vaultBookmark)

        try fm.removeItem(at: URL(fileURLWithPath: service.directory.path, isDirectory: false))
        try fm.moveItem(at: withheld, to: service.directory)
        let merged = try reopened.load(legacyDefaults: defaults)
        XCTAssertEqual(merged.autoLockMinutes, 23)
        XCTAssertEqual(merged.vaultLocationMode, .manual)
        XCTAssertEqual(merged.vaultDirectory, selected.vaultDirectory)
        XCTAssertEqual(merged.vaultBookmark, selected.vaultBookmark)

        // A readable JSON choice becomes authoritative once the pending selection is committed.
        var newer = merged
        newer.vaultBookmark = nil
        newer.vaultLocationMode = .iCloud
        try service.save(newer)
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultLocationMode, .iCloud)
        XCTAssertEqual(service.initialConfiguration(legacyDefaults: defaults).vaultLocationMode, .iCloud)
    }

    func testChoiceSucceedsWithOneDurableStoreAndFailsWhenBothAreUnavailable() throws {
        let unwritable = try XCTUnwrap(UnwritableDefaults(suiteName: suite))
        var selection = WorkspaceConfiguration()
        selection.vaultDirectory = root.appendingPathComponent("first").path
        try service.saveVaultSelection(selection, defaults: unwritable)
        XCTAssertEqual(try service.load(legacyDefaults: defaults).vaultDirectory, selection.vaultDirectory)

        try FileManager.default.removeItem(at: service.directory)
        try Data().write(to: URL(fileURLWithPath: service.directory.path, isDirectory: false))
        selection.vaultDirectory = root.appendingPathComponent("second").path
        XCTAssertThrowsError(try service.saveVaultSelection(selection, defaults: unwritable))
        XCTAssertNotEqual(service.initialConfiguration(legacyDefaults: unwritable).vaultDirectory, selection.vaultDirectory)
    }
}
