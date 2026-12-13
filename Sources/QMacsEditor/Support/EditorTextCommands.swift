import AppKit

@MainActor
enum EditorTextCommands {
    @MainActor
    private final class DocumentUndoSession {
        final class WeakTextView {
            weak var value: NSTextView?
            init(_ value: NSTextView) { self.value = value }
        }

        let manager = UndoManager()
        var isVaultDocument: Bool
        var textViews: [WeakTextView] = []
        weak var editingTextView: NSTextView?

        init(isVaultDocument: Bool) {
            self.isVaultDocument = isVaultDocument
        }
    }

    private static weak var activeEditorTextView: NSTextView?
    private static var undoSessions: [String: DocumentUndoSession] = [:]

    static func undoManager(for documentID: String, textView: NSTextView, isVaultDocument: Bool, isEditable: Bool = true) -> UndoManager {
        for session in undoSessions.values {
            session.textViews.removeAll { $0.value == nil || $0.value === textView }
        }
        let session = undoSessions[documentID] ?? DocumentUndoSession(isVaultDocument: isVaultDocument)
        session.isVaultDocument = session.isVaultDocument || isVaultDocument
        if isEditable, session.editingTextView !== textView {
            // NSTextView undo actions target a specific view; never reuse them on a recreated view.
            session.manager.removeAllActions()
            session.editingTextView = textView
        }
        session.textViews.append(DocumentUndoSession.WeakTextView(textView))
        undoSessions[documentID] = session
        return session.manager
    }

    static func unregisterEditor(_ textView: NSTextView) {
        if activeEditorTextView === textView { activeEditorTextView = nil }
        for session in undoSessions.values {
            session.textViews.removeAll { $0.value == nil || $0.value === textView }
            if session.editingTextView === textView { session.editingTextView = nil }
        }
    }

    static func discardHistory(for documentID: String) {
        undoSessions.removeValue(forKey: documentID)?.manager.removeAllActions()
    }

    static func purgeVaultHistory() {
        let vaultIDs = undoSessions.compactMap { $0.value.isVaultDocument ? $0.key : nil }
        for id in vaultIDs {
            guard let session = undoSessions.removeValue(forKey: id) else { continue }
            session.manager.removeAllActions()
            for textView in session.textViews.compactMap(\.value) {
                textView.breakUndoCoalescing()
                textView.string = ""
                if activeEditorTextView === textView { activeEditorTextView = nil }
            }
        }
    }

    static func registerEditor(_ textView: NSTextView) {
        activeEditorTextView = textView
    }

    static func undo() {
        if let editor = activeEditorTextView, !editor.isEditable { return }
        if let undoManager = activeEditorTextView?.undoManager, undoManager.canUndo {
            undoManager.undo()
        } else {
            send(Selector(("undo:")))
        }
    }

    static func redo() {
        if let editor = activeEditorTextView, !editor.isEditable { return }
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
