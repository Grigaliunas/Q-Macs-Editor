import AppKit
import SwiftUI
import XCTest
@testable import QMacsEditor

final class BufferFileServiceTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qmacs-file-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSavePreservesUnicodeEncodingAndByteOrderMark() throws {
        let directory = try temporaryDirectory()
        let text = "Šifruota pastaba 日本語 🔐\r\n"
        for encoding in BufferTextEncoding.allCases {
            let url = directory.appendingPathComponent("\(encoding.rawValue).txt")
            let original = try BufferFileService.encodeText(text, encoding: encoding, hasByteOrderMark: true)
            try original.write(to: url)
            let buffer = try BufferFileService.readBuffer(from: url)
            XCTAssertEqual(buffer.body, text)
            XCTAssertEqual(buffer.fileEncoding, encoding)
            XCTAssertTrue(buffer.hasByteOrderMark)
            let savedSignature = try BufferFileService.write(buffer, to: url)
            XCTAssertEqual(try Data(contentsOf: url), original)
            XCTAssertEqual(savedSignature, buffer.diskSignature)
        }
    }

    func testUnmarkedUTF8RemainsWithoutBOM() throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("note.md")
        try Data("Lietuviškai\n".utf8).write(to: url)
        var buffer = try BufferFileService.readBuffer(from: url)
        XCTAssertFalse(buffer.hasByteOrderMark)
        buffer.body += "Papildymas\n"
        try BufferFileService.write(buffer, to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data(buffer.body.utf8))
    }

    func testMalformedOrUnmarkedBinaryDataIsRejected() {
        XCTAssertThrowsError(try BufferFileService.decodeText(Data([0x00, 0x41, 0x00, 0x42])))
        XCTAssertThrowsError(try BufferFileService.decodeText(Data([0xFF, 0xFE, 0x41])))
        XCTAssertThrowsError(try BufferFileService.decodeText(Data([0xFE, 0xFF, 0x41])))
        XCTAssertThrowsError(try BufferFileService.decodeText(Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00])))
        XCTAssertThrowsError(try BufferFileService.decodeText(Data([0xFF, 0xFE, 0x00, 0xD8])))
        XCTAssertThrowsError(try BufferFileService.decodeText(Data([0xFF, 0x80, 0x81])))
    }

    func testExternalModificationBlocksSaveWithoutOverwritingIt() throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("note.md")
        try Data("Original".utf8).write(to: url)
        var buffer = try BufferFileService.readBuffer(from: url)
        buffer.body = "Editor modification"
        let external = Data("External modification".utf8)
        try external.write(to: url)
        XCTAssertThrowsError(try BufferFileService.write(buffer, to: url))
        XCTAssertEqual(try Data(contentsOf: url), external)
    }

    func testDeletedOriginalIsNotSilentlyRecreated() throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("note.md")
        try Data("Original".utf8).write(to: url)
        let buffer = try BufferFileService.readBuffer(from: url)
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try BufferFileService.write(buffer, to: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSaveAsOnlyReplacesTheConfirmedTargetRevision() throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("existing.md")
        try Data("Existing text".utf8).write(to: url)
        let buffer = EditorBuffer(title: "New note", body: "Replacement")
        XCTAssertThrowsError(try BufferFileService.write(buffer, to: url))
        let approvedSignature = try XCTUnwrap(BufferFileService.diskSignature(at: url))
        try Data("Changed after confirmation".utf8).write(to: url)
        XCTAssertThrowsError(try BufferFileService.write(buffer, to: url, replacingDiskSignature: approvedSignature))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Changed after confirmation")
        let latestSignature = try XCTUnwrap(BufferFileService.diskSignature(at: url))
        try BufferFileService.write(buffer, to: url, replacingDiskSignature: latestSignature)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "Replacement")
    }

    func testCanonicalIdentityResolvesSymlink() throws {
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("note.md")
        let link = directory.appendingPathComponent("alias.md")
        try Data("Text".utf8).write(to: url)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertEqual(BufferFileService.canonicalFileIdentity(for: link), BufferFileService.canonicalFileIdentity(for: url))
        XCTAssertEqual(try BufferFileService.readBuffer(from: link).sourcePath, BufferFileService.canonicalFileIdentity(for: url))
    }

    func testFileSessionStateIsExcludedFromVaultJSON() throws {
        let buffer = EditorBuffer(title: "Note", body: "Text", diskSignature: "signature",
                                  fileEncoding: .utf16LittleEndian, hasByteOrderMark: true,
                                  sourceBookmark: Data([1, 2, 3]))
        let data = try JSONEncoder().encode(buffer)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["diskSignature", "fileEncoding", "hasByteOrderMark", "sourceBookmark"] {
            XCTAssertNil(object[key])
        }
        let decoded = try JSONDecoder().decode(EditorBuffer.self, from: data)
        XCTAssertNil(decoded.diskSignature)
        XCTAssertNil(decoded.sourceBookmark)
        XCTAssertEqual(decoded.fileEncoding, .utf8)
        XCTAssertFalse(decoded.hasByteOrderMark)
    }

    @MainActor
    func testUndoIsIsolatedAcrossDocumentsAndVaultHistoryIsPurged() {
        final class TextBox { var text = "VAULT-SECRET" }
        let box = TextBox()
        let binding = Binding(get: { box.text }, set: { box.text = $0 })
        let coordinator = SyntaxTextView.Coordinator(text: binding)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        textView.delegate = coordinator
        let vaultID = UUID().uuidString
        let localID = UUID().uuidString
        coordinator.update(textView: textView, binding: binding, text: box.text, theme: .qMacs,
                           syntax: .plain, isEditable: true, documentID: vaultID, isVaultDocument: true)
        let vaultUndo = textView.undoManager!
        vaultUndo.groupsByEvent = false
        vaultUndo.beginUndoGrouping()
        textView.insertText("VAULT-EDIT", replacementRange: NSRange(location: 0, length: textView.string.utf16.count))
        vaultUndo.endUndoGrouping()
        XCTAssertTrue(vaultUndo.canUndo)

        box.text = "LOCAL-BUFFER"
        coordinator.update(textView: textView, binding: binding, text: box.text, theme: .qMacs,
                           syntax: .plain, isEditable: true, documentID: localID, isVaultDocument: false)
        let localUndo = textView.undoManager!
        XCTAssertFalse(localUndo.canUndo)
        XCTAssertFalse(vaultUndo === localUndo)
        localUndo.undo()
        XCTAssertEqual(textView.string, "LOCAL-BUFFER")

        EditorTextCommands.purgeVaultHistory()
        XCTAssertFalse(vaultUndo.canUndo)
        XCTAssertEqual(textView.string, "LOCAL-BUFFER")
        EditorTextCommands.discardHistory(for: localID)
        EditorTextCommands.unregisterEditor(textView)
    }

    @MainActor
    func testLockPurgesActiveVaultEditorAndReadOnlyPreview() {
        let id = UUID().uuidString
        let binding = Binding.constant("VAULT-SECRET")
        let editor = NSTextView(frame: .zero)
        let preview = NSTextView(frame: .zero)
        let editorCoordinator = SyntaxTextView.Coordinator(text: binding)
        let previewCoordinator = SyntaxTextView.Coordinator(text: binding)
        editor.delegate = editorCoordinator
        preview.delegate = previewCoordinator
        editorCoordinator.update(textView: editor, binding: binding, text: "VAULT-SECRET", theme: .qMacs,
                                 syntax: .plain, isEditable: true, documentID: id, isVaultDocument: true)
        previewCoordinator.update(textView: preview, binding: binding, text: "VAULT-SECRET", theme: .qMacs,
                                  syntax: .plain, isEditable: false, documentID: id, isVaultDocument: true)
        EditorTextCommands.purgeVaultHistory()
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(preview.string, "")
        XCTAssertFalse(editor.undoManager!.canUndo)
        EditorTextCommands.unregisterEditor(editor)
        EditorTextCommands.unregisterEditor(preview)
    }

    @MainActor
    func testReturningToDocumentPreservesItsUndoWithoutChangingTheOtherDocument() {
        @MainActor
        final class TextBox {
            var text: String
            init(_ text: String) { self.text = text }
            var binding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
        }
        let a = TextBox("A original")
        let b = TextBox("B original")
        let aID = UUID().uuidString
        let bID = UUID().uuidString
        let coordinator = SyntaxTextView.Coordinator(text: a.binding)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: textView.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = textView
        defer { window.contentView = nil }
        textView.delegate = coordinator
        func show(_ box: TextBox, id: String) {
            coordinator.update(textView: textView, binding: box.binding, text: box.text, theme: .qMacs,
                               syntax: .plain, isEditable: true, documentID: id, isVaultDocument: false)
        }
        func replaceText(with value: String) {
            let manager = textView.undoManager!
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            textView.insertText(value, replacementRange: NSRange(location: 0, length: textView.string.utf16.count))
            manager.endUndoGrouping()
        }

        show(a, id: aID)
        replaceText(with: "A edited")
        XCTAssertEqual(a.text, "A edited")
        let aUndo = textView.undoManager!
        show(b, id: bID)
        XCTAssertFalse(textView.undoManager!.canUndo)
        replaceText(with: "B edited")
        XCTAssertEqual(b.text, "B edited")
        let bUndo = textView.undoManager!

        show(a, id: aID)
        XCTAssertTrue(textView.undoManager === aUndo)
        XCTAssertTrue(aUndo.canUndo)
        aUndo.undo()
        XCTAssertEqual(textView.string, "A original")
        XCTAssertEqual(a.text, "A original")
        XCTAssertEqual(b.text, "B edited")
        aUndo.redo()
        XCTAssertEqual(textView.string, "A edited")
        XCTAssertEqual(a.text, "A edited")
        XCTAssertEqual(b.text, "B edited")
        aUndo.undo()

        show(b, id: bID)
        XCTAssertTrue(textView.undoManager === bUndo)
        bUndo.undo()
        XCTAssertEqual(textView.string, "B original")
        XCTAssertEqual(b.text, "B original")
        XCTAssertEqual(a.text, "A original")
        bUndo.redo()
        XCTAssertEqual(textView.string, "B edited")
        XCTAssertEqual(b.text, "B edited")
        XCTAssertEqual(a.text, "A original")
        EditorTextCommands.discardHistory(for: aID)
        EditorTextCommands.discardHistory(for: bID)
        EditorTextCommands.unregisterEditor(textView)
    }

    @MainActor
    func testDisabledEditorRejectsNativeEditsAndUndoCommands() {
        var modelText = "original"
        let binding = Binding(get: { modelText }, set: { modelText = $0 })
        let id = UUID().uuidString
        let coordinator = SyntaxTextView.Coordinator(text: binding)
        let textView = NSTextView(frame: .zero)
        textView.delegate = coordinator
        coordinator.update(textView: textView, binding: binding, text: modelText, theme: .qMacs,
                           syntax: .plain, isEditable: true, documentID: id, isVaultDocument: true)
        let manager = textView.undoManager!
        manager.groupsByEvent = false
        manager.beginUndoGrouping()
        textView.insertText("edited", replacementRange: NSRange(location: 0, length: 8))
        manager.endUndoGrouping()
        XCTAssertEqual(modelText, "edited")
        coordinator.update(textView: textView, binding: binding, text: modelText, theme: .qMacs,
                           syntax: .plain, isEditable: false, documentID: id, isVaultDocument: true)
        XCTAssertNil(coordinator.undoManager(for: textView))
        EditorTextCommands.undo()
        EditorTextCommands.redo()
        textView.insertText("blocked", replacementRange: NSRange(location: 0, length: 6))
        XCTAssertEqual(textView.string, "edited")
        XCTAssertEqual(modelText, "edited")
        coordinator.update(textView: textView, binding: binding, text: modelText, theme: .qMacs,
                           syntax: .plain, isEditable: true, documentID: id, isVaultDocument: true)
        XCTAssertTrue(manager.canUndo)
        EditorTextCommands.undo()
        XCTAssertEqual(textView.string, "original")
        XCTAssertEqual(modelText, "original")
        EditorTextCommands.discardHistory(for: id)
        EditorTextCommands.unregisterEditor(textView)
    }
}
