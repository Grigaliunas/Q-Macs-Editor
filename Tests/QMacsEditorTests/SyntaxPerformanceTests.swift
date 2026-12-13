import AppKit
import SwiftUI
import XCTest
@testable import QMacsEditor

final class SyntaxPerformanceTests: XCTestCase {
    @MainActor
    private final class TextBox {
        var text: String
        init(_ text: String) { self.text = text }
        var binding: Binding<String> { Binding(get: { self.text }, set: { self.text = $0 }) }
    }

    private final class AttributeEditObserver: NSObject, NSTextStorageDelegate {
        var affectedRange: NSRange?

        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                         range editedRange: NSRange, changeInLength delta: Int) {
            guard editedMask.contains(.editedAttributes) else { return }
            affectedRange = affectedRange.map { NSUnionRange($0, editedRange) } ?? editedRange
        }
    }

    /// Reports highlighter cost without a window or drawing; this is a benchmark, not a hardware-specific time gate.
    @MainActor
    func testMarkdownColdHighlightAndWarmSingleCharacterEdit() {
        let sample = "# Heading 42\n\n- [ ] TODO next task\nA **bold** word, `inline code`, [link](https://example.invalid/path) and \"quoted\" text.\n> note 123.4\n\n"
        let plainLine = "\nordinary final text\n"
        for bytes in [20 * 1024, 200 * 1024, 1024 * 1024] {
            let prefixBytes = bytes - plainLine.utf8.count
            let fixture = String(repeating: sample, count: prefixBytes / sample.utf8.count)
                + String(sample.prefix(prefixBytes % sample.utf8.count)) + plainLine
            let box = TextBox(fixture)
            let id = UUID().uuidString
            let coordinator = SyntaxTextView.Coordinator(text: box.binding)
            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            textView.delegate = coordinator

            let coldStart = ContinuousClock.now
            coordinator.update(textView: textView, binding: box.binding, text: fixture, theme: .qMacs,
                               syntax: .markdown, isEditable: true, documentID: id, isVaultDocument: false)
            let cold = coldStart.duration(to: .now)
            let manager = textView.undoManager!
            manager.groupsByEvent = false
            manager.beginUndoGrouping()
            let editRange = NSRange(location: fixture.utf16.count - 7, length: 0)
            let expected = (fixture as NSString).replacingCharacters(in: editRange, with: "x")
            let warmStart = ContinuousClock.now
            textView.insertText("x", replacementRange: editRange)
            let warm = warmStart.duration(to: .now)
            manager.endUndoGrouping()

            print("SYNTAX_BENCHMARK bytes=\(bytes) cold=\(cold) warm_edit=\(warm)")
            XCTAssertTrue(textView.string == expected, "Insertion changed unrelated content")
            XCTAssertTrue(box.text == textView.string, "Insertion did not update the binding")
            manager.undo()
            XCTAssertTrue(textView.string == fixture, "Undo did not restore the document")
            XCTAssertTrue(box.text == fixture, "Undo did not update the binding")
            EditorTextCommands.discardHistory(for: id)
            EditorTextCommands.unregisterEditor(textView)
        }
    }

    @MainActor
    func testLargeStructuralEdits() throws {
        let fixtures: [(SyntaxProfile, String)] = [
            (.markdown, "# Heading 42\n\n- [ ] TODO text with **bold** and `inline` markup.\n"),
            (.html, "<section class=\"item\">text 42</section>\n<!-- a comment -->\n"),
            (.css, ".item { color: #fed123; padding: 12px; }\n/* a comment */\n"),
            (.lisp, "(def label \"value 42\")\n; a comment\n")
        ]
        for (profile, sample) in fixtures {
            let fixture = String(repeating: sample, count: 1_048_576 / sample.utf8.count)
            let box = TextBox(fixture)
            let id = UUID().uuidString
            let coordinator = SyntaxTextView.Coordinator(text: box.binding)
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            view.delegate = coordinator
            let start = ContinuousClock.now
            coordinator.update(textView: view, binding: box.binding, text: fixture, theme: .qMacs,
                               syntax: profile, isEditable: true, documentID: id, isVaultDocument: false)
            let cold = start.duration(to: .now)
            let index = (fixture.utf16.count / 2 / sample.utf16.count) * sample.utf16.count + 3
            let observer = AttributeEditObserver()
            let storage = try XCTUnwrap(view.textStorage)
            storage.delegate = observer
            for (name, insertion) in [("type", "x"), ("enter", "\n"), ("paste", "first line\n- second line\n")] {
                observer.affectedRange = nil
                let expected = (box.text as NSString).replacingCharacters(in: NSRange(location: index, length: 0), with: insertion)
                let start = ContinuousClock.now
                view.insertText(insertion, replacementRange: NSRange(location: index, length: 0))
                let duration = start.duration(to: .now)
                XCTAssertTrue(box.text == expected)
                // These changes are local to a repeated, balanced snippet. TextKit must only
                // receive attribute changes in its neighborhood, regardless of hardware speed.
                let affected = try XCTUnwrap(observer.affectedRange)
                let margin = 4 * sample.utf16.count
                XCTAssertGreaterThanOrEqual(affected.location, index - margin, "\(profile.id) \(name)")
                XCTAssertLessThanOrEqual(NSMaxRange(affected), index + insertion.utf16.count + margin, "\(profile.id) \(name)")
                print("STRUCTURAL_BENCHMARK syntax=\(profile.id) bytes=\(fixture.utf8.count) cold=\(cold) edit=\(name) duration=\(duration)")
            }
            EditorTextCommands.discardHistory(for: id)
            EditorTextCommands.unregisterEditor(view)
        }
    }

    @MainActor
    func testOverlappingTokensKeepTheirColorsWhenSwiftUIUpdatesTheEditor() throws {
        let box = TextBox("# TODO 42")
        let id = UUID().uuidString
        let coordinator = SyntaxTextView.Coordinator(text: box.binding)
        let view = NSTextView(frame: .zero)
        view.delegate = coordinator
        defer { EditorTextCommands.discardHistory(for: id); EditorTextCommands.unregisterEditor(view) }

        coordinator.update(textView: view, binding: box.binding, text: box.text, theme: .qMacs,
                           syntax: .markdown, isEditable: true, documentID: id, isVaultDocument: false)
        view.insertText("!", replacementRange: NSRange(location: 9, length: 0))
        coordinator.update(textView: view, binding: box.binding, text: box.text, theme: .qMacs,
                           syntax: .markdown, isEditable: true, documentID: id, isVaultDocument: false)
        let storage = try XCTUnwrap(view.textStorage)
        for (index, hex) in [(0, EditorTheme.qMacs.keyword), (2, EditorTheme.qMacs.warning),
                             (7, EditorTheme.qMacs.number), (9, EditorTheme.qMacs.keyword)] {
            XCTAssertEqual(storage.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor,
                           NSColor(hex: hex, fallback: .black))
        }
    }

    @MainActor
    func testIncrementalHighlightMatchesFullForEscapesMultilineAndDeletion() {
        let cases: [(SyntaxProfile, String, [(String, String)])] = [
            (.markdown, "# Heading\nordinary text **bold** and `code`\nnext text\n", [("ordinary", "ordinaryx"), ("ordinaryx", "ordinar")]),
            (.markdown, "first plain line\n`start\nmiddle words\nend`\nlast plain line\n", [("plain", "plainx"), ("middle", "middlex")]),
            (.markdown, "**start\nmiddle words\nend**\nlast plain\n", [("middle", "center"), ("end**", "end")]),
            (.markdown, "# Ūdra 🦦\r\n\r\nfirst [two\nlines] and **end**\nlast\n",
             [("first", "first\n- second"), ("two", "two\r\nnew"), ("lines]", "lines"),
              ("last", "last]"), ("\r\n\r\n", "\n"), ("🦦", "ą")]),
            (.swift, "let value = \"a \\\"quoted\\\" word\"\nnext plain\n", [("quoted", "quotedx"), ("\\\"", "\"")]),
            (.swift, "first plain\n\"start\nmiddle words\nend\"\nlast plain\n", [("plain", "plainx"), ("middle", "center"), ("start\n", "start")]),
            (.html, "<!-- first\nmiddle\nlast -->\n<p>next</p>\n", [("middle", "center"), ("-->\n", "\n")]),
            (.html, "<!-- note -->\n<p>words</p>\n<!-- later -->\nlast",
             [("note -->", "note"), ("later", "later -->\n<!-- new"), ("last", "Žąsis 🪶")]),
            (.css, "/* first\nmiddle\nlast */\np { color: #ff0000; }\n", [("middle", "center"), ("*/", "")]),
            (.css, "body\n{ color: red }\n/* multi\nend */\n.last { x: 1 }",
             [("body", "body\n.note"), ("*/", ""), ("x:", "*/ x:")]),
            (.lisp, "(def \"first\nmiddle\nlast\")\n; next\n", [("middle", "center")]),
            (.lisp, "(def a \"a\")\n(def b \"b\")\n; next\n",
             [("a\"", "a"), ("; next", "; \"next\""), ("def b", "def\r\nb")]),
            (.yaml, "\n\nkey: value\nordinary line\n", [("ordinary line", ""), ("value", "valuex")]),
            (.yaml, "\n\nordinary line\n", [("ordinary line", "key: value")]),
            (.toml, "\n\nordinary line\n", [("ordinary line", "key = value")]),
            (.markdown, "\n\nordinary line\n", [("ordinary line", "- next item")])
        ]
        for (syntax, initial, edits) in cases {
            let box = TextBox(initial)
            let id = UUID().uuidString
            let coordinator = SyntaxTextView.Coordinator(text: box.binding)
            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            textView.delegate = coordinator
            coordinator.update(textView: textView, binding: box.binding, text: box.text, theme: .qMacs,
                               syntax: syntax, isEditable: true, documentID: id, isVaultDocument: false)
            for (needle, replacement) in edits {
                let range = (box.text as NSString).range(of: needle)
                XCTAssertNotEqual(range.location, NSNotFound)
                guard range.location != NSNotFound else { continue }
                let expectedText = (box.text as NSString).replacingCharacters(in: range, with: replacement)
                textView.insertText(replacement, replacementRange: range)
                let fullID = UUID().uuidString
                let fullBinding = Binding.constant(expectedText)
                let fullCoordinator = SyntaxTextView.Coordinator(text: fullBinding)
                let fullView = NSTextView(frame: .zero)
                fullView.delegate = fullCoordinator
                fullCoordinator.update(textView: fullView, binding: fullBinding, text: expectedText, theme: .qMacs,
                                       syntax: syntax, isEditable: false, documentID: fullID, isVaultDocument: false)
                XCTAssertTrue(textView.string == expectedText, "Content mismatch in \(syntax.id)")
                XCTAssertTrue(box.text == expectedText, "Binding mismatch in \(syntax.id)")
                XCTAssertTrue(textView.textStorage!.isEqual(to: fullView.textStorage!),
                              "Incremental colors differ from full colors in \(syntax.id), edit \(needle)")
                EditorTextCommands.discardHistory(for: fullID)
                EditorTextCommands.unregisterEditor(fullView)
            }
            EditorTextCommands.discardHistory(for: id)
            EditorTextCommands.unregisterEditor(textView)
        }
    }
}
