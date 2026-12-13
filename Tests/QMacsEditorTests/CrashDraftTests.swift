import XCTest
@testable import QMacsEditor

@MainActor
final class CrashDraftTests: XCTestCase {
    private struct Fixture {
        let root: URL
        let configuration: ConfigurationService
        let defaults: UserDefaults

        var journal: URL { root.appendingPathComponent("checkpoints", isDirectory: true) }

        @MainActor
        func launch() -> WorkspaceStore {
            WorkspaceStore(configurationService: configuration, legacyDefaults: defaults, recoveryRoot: journal)
        }

        func fileCheckpoints() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: journal, includingPropertiesForKeys: nil)
                .map { $0.appendingPathComponent("files.json") }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    private func fixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qmacs-draft-test-\(UUID().uuidString)", isDirectory: true)
        let configuration = ConfigurationService(directory: root.appendingPathComponent("config"))
        var settings = WorkspaceConfiguration()
        settings.defaultFilesDirectory = root.path
        settings.vaultDirectory = root.appendingPathComponent("vault").path
        try configuration.save(settings)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        let suite = "qmacs-draft-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return Fixture(root: root, configuration: configuration, defaults: defaults)
    }

    func testEditingSchedulesACheckpointAndActiveSessionsKeepTheirOwnDrafts() async throws {
        let fixture = try fixture()
        var editing: WorkspaceStore? = fixture.launch()
        editing?.updateSelectedBody("An unsaved ordinary document")
        let deadline = ContinuousClock.now + .seconds(8)
        while try fixture.fileCheckpoints().isEmpty && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(try fixture.fileCheckpoints().count, 1)

        let otherWindow = fixture.launch()
        XCTAssertTrue(otherWindow.pendingCrashDrafts.isEmpty)
        editing = nil
        let afterInterruption = fixture.launch()
        XCTAssertEqual(afterInterruption.pendingCrashDrafts.count, 1)
        let claimed = try XCTUnwrap(afterInterruption.pendingCrashDrafts.first)
        let otherLaunch = fixture.launch()
        XCTAssertTrue(otherLaunch.pendingCrashDrafts.isEmpty)
        await afterInterruption.discardCrashDraft(claimed)
        XCTAssertTrue(afterInterruption.pendingCrashDrafts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: claimed.url.path))
        XCTAssertTrue(otherWindow.pendingCrashDrafts.isEmpty)
        XCTAssertTrue(fixture.launch().pendingCrashDrafts.isEmpty)
    }

    func testRestoredCopiesRetainEditsIncludingEmptyContentAndLoseAccessToOriginalFiles() async throws {
        let fixture = try fixture()
        let changed = fixture.root.appendingPathComponent("changed.md")
        let emptied = fixture.root.appendingPathComponent("emptied.md")
        try "Original text".write(to: changed, atomically: true, encoding: .utf8)
        try "Remove these words".write(to: emptied, atomically: true, encoding: .utf8)
        do {
            let editing = fixture.launch()
            editing.openFiles(at: [changed])
            editing.updateSelectedBody("My unsaved change")
            editing.openFiles(at: [emptied])
            editing.updateSelectedBody("")
            await editing.flushDraftRecovery()
            XCTAssertNil(editing.checkpointError)
        }
        try "External replacement".write(to: changed, atomically: true, encoding: .utf8)

        let reopened = fixture.launch()
        let item = try XCTUnwrap(reopened.pendingCrashDrafts.first)
        XCTAssertFalse(item.isVault)
        XCTAssertFalse(reopened.buffers.contains { $0.title == "changed.md" })
        await reopened.restoreCrashDraft(item)
        XCTAssertTrue(reopened.pendingCrashDrafts.isEmpty, reopened.statusMessage)
        for (name, expected) in [("changed.md", "My unsaved change"), ("emptied.md", "")] {
            let copy = try XCTUnwrap(reopened.buffers.first { $0.title == name })
            XCTAssertEqual(copy.body, expected)
            XCTAssertNil(copy.sourcePath)
            XCTAssertNil(copy.sourceBookmark)
            XCTAssertNil(copy.diskSignature)
            XCTAssertTrue(reopened.isBufferDirty(copy), name)
        }
        XCTAssertEqual(try String(contentsOf: changed, encoding: .utf8), "External replacement")
        XCTAssertEqual(try String(contentsOf: emptied, encoding: .utf8), "Remove these words")
    }

    func testSavingAndNormalQuitLeaveNoRecoveredDrafts() async throws {
        let fixture = try fixture()
        let url = fixture.root.appendingPathComponent("ordinary.md")
        try "Previously saved".write(to: url, atomically: true, encoding: .utf8)
        do {
            let editing = fixture.launch()
            editing.openFiles(at: [url])
            editing.updateSelectedBody("Explicitly saved")
            await editing.flushDraftRecovery()
            XCTAssertEqual(try fixture.fileCheckpoints().count, 1)
            editing.saveSelectedBuffer()
            await editing.flushDraftRecovery()
            XCTAssertTrue(try fixture.fileCheckpoints().isEmpty)
            let canQuit = await editing.prepareForTermination()
            XCTAssertTrue(canQuit)
        }
        XCTAssertTrue(fixture.launch().pendingCrashDrafts.isEmpty)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Explicitly saved")
    }
}
