import Foundation
import XCTest
@testable import QMacsEditor

final class LocalFileMetadataTests: XCTestCase {
    @MainActor
    private func workspace() throws -> (URL, WorkspaceStore) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let config = ConfigurationService(directory: root.appendingPathComponent("config"))
        var preferences = WorkspaceConfiguration()
        preferences.vaultDirectory = root.appendingPathComponent("vault").path
        preferences.defaultFilesDirectory = root.path
        try config.save(preferences)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return (root, WorkspaceStore(configurationService: config))
    }

    @MainActor
    func testDraftTitleRemainsEditableAndLocalFileMetadataComesFromTheFileName() throws {
        let (root, store) = try workspace()
        XCTAssertFalse(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        store.updateSelectedTitle("Meeting.md")
        XCTAssertTrue(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        XCTAssertEqual(store.selectedBuffer?.title, "Meeting.md")

        let url = root.appendingPathComponent("minutes.md")
        try "Original text".write(to: url, atomically: true, encoding: .utf8)
        store.openFiles(at: [url])
        store.updateSelectedTitle("Uncommitted rename.md")
        store.updateSelectedKind(.rqmod)
        store.updateSelectedTags(["custom"])
        let original = try XCTUnwrap(store.selectedBuffer)
        XCTAssertFalse(store.isBufferDirty(original))
        XCTAssertEqual(original.title, "minutes.md")
        XCTAssertEqual(original.kind, .note)
        XCTAssertEqual(original.tags, ["file", "note", "md"])

        store.updateSelectedBody("Saved text")
        store.saveSelectedBuffer()
        XCTAssertFalse(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))
        store.closeSelectedBuffer()
        store.openFiles(at: [url])
        XCTAssertEqual(store.selectedBuffer?.body, "Saved text")
        XCTAssertEqual(store.selectedBuffer?.tags, original.tags)
    }

    @MainActor
    func testRenamedDocumentPreservesItsTextAndReopensWithTheSameMetadata() throws {
        let (root, store) = try workspace()
        let source = root.appendingPathComponent("commands.txt")
        let target = root.appendingPathComponent("commands.sh")
        let recycled = root.appendingPathComponent("recycled-original")
        try "Original".write(to: source, atomically: true, encoding: .utf8)
        store.openFiles(at: [source])
        store.updateSelectedBody("echo hello")
        let document = try XCTUnwrap(store.selectedBuffer)
        let selection = BufferFileService.SaveSelection(url: target, kind: .terminal, fileExtension: "sh")
        store.renameOrMoveFile(document, to: selection) { try FileManager.default.moveItem(at: $0, to: recycled) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: recycled, encoding: .utf8), "Original")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "echo hello")
        let renamed = try XCTUnwrap(store.selectedBuffer)
        XCTAssertEqual(renamed.id, document.id)
        XCTAssertEqual(renamed.title, "commands.sh")
        XCTAssertEqual(renamed.kind, .terminal)
        XCTAssertEqual(renamed.tags, ["file", "terminal", "sh"])
        XCTAssertFalse(store.isBufferDirty(renamed))

        store.closeSelectedBuffer()
        store.openFiles(at: [target])
        let reopened = try XCTUnwrap(store.selectedBuffer)
        XCTAssertEqual(reopened.title, renamed.title)
        XCTAssertEqual(reopened.kind, renamed.kind)
        XCTAssertEqual(reopened.tags, renamed.tags)
        XCTAssertEqual(reopened.body, renamed.body)
    }

    @MainActor
    func testRenameKeepsExternallyModifiedOriginalAndRejectsChangedDestination() throws {
        let (root, store) = try workspace()
        let source = root.appendingPathComponent("a.md")
        let target = root.appendingPathComponent("b.md")
        try "Original".write(to: source, atomically: true, encoding: .utf8)
        store.openFiles(at: [source])
        store.updateSelectedBody("Local edits")
        let document = try XCTUnwrap(store.selectedBuffer)
        let selection = BufferFileService.SaveSelection(url: target, kind: .note, fileExtension: "md")
        try "External destination".write(to: target, atomically: true, encoding: .utf8)
        store.renameOrMoveFile(document, to: selection) { _ in XCTFail("Destination conflict must preserve the original") }
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "External destination")
        XCTAssertEqual(store.selectedBuffer?.title, "a.md")
        XCTAssertTrue(store.isBufferDirty(try XCTUnwrap(store.selectedBuffer)))

        try FileManager.default.removeItem(at: target)
        try "External source".write(to: source, atomically: true, encoding: .utf8)
        store.renameOrMoveFile(document, to: selection) { _ in XCTFail("A modified original must be kept") }
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "External source")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "Local edits")
        XCTAssertEqual(store.selectedBuffer?.title, "b.md")
        XCTAssertTrue(store.statusMessage.contains("original was retained"))
    }

    @MainActor
    func testVaultMetadataSurvivesLockAndUnlock() async throws {
        let (root, store) = try workspace()
        let password = "Synthetic-Birch-Orchard!47"
        guard store.vaultDirectoryPath == root.appendingPathComponent("vault").path else {
            return XCTFail("The fixture must use its temporary vault folder")
        }
        store.masterPassword = password
        store.selectedMFAMethod = .none
        await store.createVaultAsync()
        guard !store.isLocked else { return XCTFail(store.statusMessage) }
        store.createVaultBuffer(kind: .note)
        store.updateSelectedTitle("Private draft")
        store.updateSelectedKind(.dashboard)
        store.updateSelectedTags(["private"])
        let document = try XCTUnwrap(store.selectedBuffer)
        await store.lockVault()
        XCTAssertTrue(store.isLocked)
        store.masterPassword = password
        await store.unlockVault()
        let reopened = try XCTUnwrap(store.buffers.first(where: { $0.id == document.id }))
        XCTAssertEqual(reopened.title, "Private draft")
        XCTAssertEqual(reopened.kind, .dashboard)
        XCTAssertEqual(reopened.tags, ["private"])
        XCTAssertFalse(store.isBufferDirty(reopened))
    }
}
