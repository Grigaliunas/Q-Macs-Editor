import AppKit

enum EditorTextCommands {
    private static weak var activeEditorTextView: NSTextView?

    static func registerEditor(_ textView: NSTextView) {
        activeEditorTextView = textView
    }

    static func undo() {
        if let undoManager = activeEditorTextView?.undoManager, undoManager.canUndo {
            undoManager.undo()
        } else {
            send(Selector(("undo:")))
        }
    }

    static func redo() {
        if let undoManager = activeEditorTextView?.undoManager, undoManager.canRedo {
            undoManager.redo()
        } else {
            send(Selector(("redo:")))
        }
    }

    static func cut() {
        if let textView = activeEditorTextView, textView.window != nil {
            textView.cut(nil)
        } else {
            send(#selector(NSText.cut(_:)))
        }
    }

    static func copy() {
        if let textView = activeEditorTextView, textView.window != nil {
            textView.copy(nil)
        } else {
            send(#selector(NSText.copy(_:)))
        }
    }

    static func paste() {
        if let textView = activeEditorTextView, textView.window != nil {
            textView.paste(nil)
        } else {
            send(#selector(NSText.paste(_:)))
        }
    }

    static func selectAll() {
        if let textView = activeEditorTextView, textView.window != nil {
            textView.selectAll(nil)
        } else {
            send(#selector(NSText.selectAll(_:)))
        }
    }

    @discardableResult
    static func insert(_ text: String) -> Bool {
        guard let textView = activeEditorTextView, textView.window != nil else {
            return send(#selector(NSText.insertText(_:)), object: text)
        }
        textView.insertText(text, replacementRange: textView.selectedRange())
        return true
    }

    @discardableResult
    private static func send(_ selector: Selector, object: Any? = nil) -> Bool {
        NSApp.sendAction(selector, to: nil, from: object)
    }
}
