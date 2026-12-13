import AppKit
import SwiftUI

struct SyntaxTextView: NSViewRepresentable {
    @Binding var text: String
    let theme: EditorTheme
    let syntax: SyntaxProfile
    var isEditable = true
    var documentID: String? = nil
    var isVaultDocument = false

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 18, height: 14)
        textView.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.minSize = NSSize(width: 0, height: scrollView.contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        scrollView.backgroundColor = NSColor(hex: theme.background, fallback: .black)
        guard let textView = scrollView.documentView as? NSTextView else {
            return
        }

        context.coordinator.update(textView: textView, binding: $text, text: text, theme: theme,
                                   syntax: syntax, isEditable: isEditable, documentID: documentID,
                                   isVaultDocument: isVaultDocument)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        EditorTextCommands.unregisterEditor(textView)
        textView.delegate = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding private var text: String
        private var theme = EditorTheme.qMacs
        private var syntax = SyntaxProfile.plain
        private var lastThemeSignature = ""
        private var lastSyntaxID = ""
        private var isApplying = false
        private var currentDocumentID: String?
        private let anonymousDocumentID = UUID().uuidString
        private var documentUndoManager = UndoManager()
        private var regexCache: [String: NSRegularExpression] = [:]
        private weak var currentTextView: NSTextView?
        private var highlightRules: [SyntaxHighlightRule] = []
        private enum PendingEdit {
            case single(range: NSRange, oldLength: Int, replacementLength: Int)
            case batch
        }
        private var pendingEdit: PendingEdit?

        init(text: Binding<String>) {
            _text = text
        }

        func update(textView: NSTextView, binding: Binding<String>, text: String, theme: EditorTheme,
                    syntax: SyntaxProfile, isEditable: Bool, documentID: String?, isVaultDocument: Bool) {
            _text = binding
            currentTextView = textView
            self.theme = theme
            self.syntax = syntax

            let effectiveDocumentID = documentID ?? anonymousDocumentID
            let changedDocument = currentDocumentID != effectiveDocumentID
            if changedDocument {
                textView.breakUndoCoalescing()
                for name in [Notification.Name.NSUndoManagerDidUndoChange, Notification.Name.NSUndoManagerDidRedoChange] {
                    NotificationCenter.default.removeObserver(self, name: name, object: documentUndoManager)
                }
                currentDocumentID = effectiveDocumentID
                documentUndoManager = EditorTextCommands.undoManager(for: effectiveDocumentID,
                    textView: textView, isVaultDocument: isVaultDocument, isEditable: isEditable)
                for name in [Notification.Name.NSUndoManagerDidUndoChange, Notification.Name.NSUndoManagerDidRedoChange] {
                    NotificationCenter.default.addObserver(self, selector: #selector(undoOrRedoCompleted(_:)),
                                                          name: name, object: documentUndoManager)
                }
                pendingEdit = nil
            }

            let appearanceChanged = theme.signature != lastThemeSignature
            if appearanceChanged || changedDocument || isEditable != textView.isEditable {
                configure(textView, isEditable: isEditable)
            }

            let selectedRanges = changedDocument ? [NSValue(range: NSRange(location: 0, length: 0))] : textView.selectedRanges
            let modelReplacedText = textView.string != text
            if modelReplacedText {
                // A model-side replacement cannot safely retain edits against old ranges.
                if !changedDocument { documentUndoManager.removeAllActions() }
                pendingEdit = nil
                documentUndoManager.disableUndoRegistration()
                isApplying = true
                textView.string = text
                isApplying = false
                documentUndoManager.enableUndoRegistration()
            }

            if appearanceChanged || changedDocument || modelReplacedText || syntax.id != lastSyntaxID {
                applyHighlighting(to: textView)
                restore(selectedRanges, in: textView)
                lastThemeSignature = theme.signature
                lastSyntaxID = syntax.id
            }
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            view.isEditable ? documentUndoManager : nil
        }

        @objc private func undoOrRedoCompleted(_ notification: Notification) {
            // NSTextView may still observe its first undo manager after the delegate changes managers.
            // Explicitly synchronize the model; avoid a duplicate pass when AppKit already notified us.
            guard let textView = currentTextView, !isApplying, text != textView.string else { return }
            pendingEdit = nil
            textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                      replacementString: String?) -> Bool {
            guard textView.isEditable else { pendingEdit = nil; return false }
            guard pendingEdit == nil, let replacementString, let length = textView.textStorage?.length,
                  affectedCharRange.location != NSNotFound, NSMaxRange(affectedCharRange) <= length else {
                pendingEdit = .batch
                return true
            }
            pendingEdit = .single(range: affectedCharRange, oldLength: length, replacementLength: replacementString.utf16.count)
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplying, let textView = notification.object as? NSTextView else {
                return
            }

            let selectedRanges = textView.selectedRanges
            let newText = textView.string
            text = newText
            let edit = pendingEdit
            pendingEdit = nil
            if let storage = textView.textStorage, case let .single(range, oldLength, replacementLength) = edit,
               storage.length == oldLength + replacementLength - range.length {
                var dirty = NSRange(location: range.location, length: replacementLength)
                for i in highlightRules.indices {
                    highlightRules[i].update(in: newText, edit: range, replacementLength: replacementLength,
                                             newLength: storage.length, dirty: &dirty)
                }
                paint(in: storage, range: dirty)
                textView.typingAttributes = baseAttributes
            } else {
                applyHighlighting(to: textView)
            }
            if textView.selectedRanges != selectedRanges { restore(selectedRanges, in: textView) }
        }

        private func configure(_ textView: NSTextView, isEditable: Bool) {
            textView.isEditable = isEditable
            textView.allowsUndo = isEditable
            textView.isSelectable = true
            if isEditable {
                EditorTextCommands.registerEditor(textView)
            }

            let background = NSColor(hex: theme.background, fallback: .black)
            let foreground = NSColor(hex: theme.foreground, fallback: .white)
            let accent = NSColor(hex: theme.accent, fallback: .systemTeal)
            let selection = NSColor(hex: theme.selection, fallback: .selectedTextBackgroundColor)

            textView.backgroundColor = background
            textView.textColor = foreground
            textView.insertionPointColor = accent
            textView.selectedTextAttributes = [
                .backgroundColor: selection,
                .foregroundColor: foreground
            ]
            textView.typingAttributes = baseAttributes
        }

        private var baseAttributes: [NSAttributedString.Key: Any] {
            [
                .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
                .foregroundColor: NSColor(hex: theme.foreground, fallback: .white),
                .backgroundColor: NSColor.clear
            ]
        }

        private func applyHighlighting(to textView: NSTextView) {
            guard let storage = textView.textStorage else {
                return
            }

            let source = textView.string
            let fullRange = NSRange(location: 0, length: storage.length)
            highlightRules.removeAll(keepingCapacity: true)

            switch syntax.id {
            case SyntaxProfile.markdown.id:
                applyMarkdown(source: source, range: fullRange)
            case SyntaxProfile.lisp.id:
                applyLisp(source: source, range: fullRange)
            case SyntaxProfile.rqmod.id:
                applyRqmod(source: source, range: fullRange)
            case SyntaxProfile.json.id:
                applyJson(source: source, range: fullRange)
            case SyntaxProfile.yaml.id:
                applyYaml(source: source, range: fullRange)
            case SyntaxProfile.toml.id:
                applyToml(source: source, range: fullRange)
            case SyntaxProfile.swift.id:
                applySwift(source: source, range: fullRange)
            case SyntaxProfile.rust.id:
                applyRust(source: source, range: fullRange)
            case SyntaxProfile.javascript.id:
                applyJavaScript(source: source, range: fullRange)
            case SyntaxProfile.python.id:
                applyPython(source: source, range: fullRange)
            case SyntaxProfile.shell.id:
                applyShell(source: source, range: fullRange)
            case SyntaxProfile.sql.id:
                applySQL(source: source, range: fullRange)
            case SyntaxProfile.html.id:
                applyHTML(source: source, range: fullRange)
            case SyntaxProfile.css.id:
                applyCSS(source: source, range: fullRange)
            default:
                break
            }

            apply(pattern: #"\b\d+(?:\.\d+)?(?:mo|y|d)?\b"#, color: roleColor(.number), source: source, range: fullRange)
            apply(pattern: #""(?:\\.|[^"\\])*""#, color: roleColor(.string), source: source, range: fullRange)
            apply(pattern: #"(?i)\b(TODO|FIXME|WARNING|WARN)\b"#, color: roleColor(.warning), source: source, range: fullRange)

            paint(in: storage, range: fullRange)
            textView.typingAttributes = baseAttributes
        }

        private func applyMarkdown(source: String, range: NSRange) {
            apply(pattern: #"^#{1,6}\s.*$"#, color: roleColor(.keyword), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"`[^`]+`"#, color: roleColor(.string), source: source, range: range)
            apply(pattern: #"\[[^\]]+\]"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"\([^)]+\)"#, color: roleColor(.string), source: source, range: range)
            apply(pattern: #"(\*\*|__)[^*_]+(\*\*|__)"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"^\s*>.*$"#, color: roleColor(.string), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"^\s*[-*+]\s"#, color: roleColor(.keyword), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyLisp(source: String, range: NSRange) {
            apply(pattern: #"\b(def|defun|lambda|let|let\*|if|cond|loop|progn|quote|setq|count-buffers|list-titles|find-tag|word-count)\b"#, color: roleColor(.keyword), source: source, range: range)
            apply(pattern: #";.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"[()]"#, color: roleColor(.type), source: source, range: range)
        }

        private func applyRqmod(source: String, range: NSRange) {
            let keywords = #"audit|targets|layers|transit|use|rest|score|mosca|backend|provider|emit|max_width|output|formats|theme"#
            let types = #"qars_ni|quantum|tls|ssh|certs|openssl|jwt|runtime|vault|backups|kms|json|cbom|qasm|qasm2|spinqit"#
            apply(pattern: "\\b(\(keywords))\\b", color: roleColor(.keyword), source: source, range: range)
            apply(pattern: "\\b(\(types))\\b", color: roleColor(.type), source: source, range: range)
        }

        private func applyJson(source: String, range: NSRange) {
            apply(pattern: #""[^"\\]*(?:\\.[^"\\]*)*"\s*:"# , color: roleColor(.keyword), source: source, range: range)
            apply(pattern: #"\b(true|false|null)\b"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"[{}\[\],:]"#, color: roleColor(.type), source: source, range: range)
        }

        private func applyYaml(source: String, range: NSRange) {
            apply(pattern: #"^\s*[A-Za-z0-9_.-]+\s*:"#, color: roleColor(.keyword), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"^\s*-\s"#, color: roleColor(.type), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"\b(true|false|null|yes|no|on|off)\b"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"#.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyToml(source: String, range: NSRange) {
            apply(pattern: #"^\s*\[[^\]]+\]"#, color: roleColor(.type), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"^\s*[A-Za-z0-9_.-]+\s*="#, color: roleColor(.keyword), source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"\b(true|false)\b"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"#.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applySwift(source: String, range: NSRange) {
            applyCode(source: source, range: range, keywords: "actor|associatedtype|case|class|defer|enum|extension|for|func|guard|if|import|in|init|let|private|protocol|public|return|self|static|struct|switch|throw|throws|try|var|while")
        }

        private func applyRust(source: String, range: NSRange) {
            applyCode(source: source, range: range, keywords: "as|async|await|crate|enum|fn|for|impl|in|let|loop|match|mod|move|mut|pub|ref|return|self|Self|struct|trait|type|unsafe|use|where|while")
        }

        private func applyJavaScript(source: String, range: NSRange) {
            applyCode(source: source, range: range, keywords: "async|await|break|case|catch|class|const|continue|default|else|export|extends|finally|for|from|function|if|import|interface|let|new|return|switch|throw|try|type|var|while|yield")
        }

        private func applyPython(source: String, range: NSRange) {
            applyCode(source: source, range: range, keywords: "and|as|assert|async|await|break|class|continue|def|elif|else|except|False|finally|for|from|if|import|in|is|lambda|None|not|or|pass|raise|return|True|try|while|with|yield")
            apply(pattern: #"#.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyShell(source: String, range: NSRange) {
            apply(pattern: #"\b(alias|case|cd|do|done|echo|elif|else|esac|export|fi|for|function|if|in|local|read|return|set|then|while)\b"#, color: roleColor(.keyword), source: source, range: range)
            apply(pattern: #"\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]+\}"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"(^|\s)-{1,2}[A-Za-z0-9][A-Za-z0-9-]*"#, color: roleColor(.number), source: source, range: range)
            apply(pattern: #"#.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applySQL(source: String, range: NSRange) {
            apply(pattern: #"\b(ALTER|AND|AS|BEGIN|BY|CREATE|DELETE|DROP|FROM|GROUP|HAVING|INSERT|INTO|JOIN|KEY|LEFT|LIMIT|NOT|NULL|ON|OR|ORDER|PRIMARY|RIGHT|SELECT|SET|TABLE|UPDATE|VALUES|WHERE)\b"#, color: roleColor(.keyword), source: source, range: range, options: [.caseInsensitive])
            apply(pattern: #"--.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyHTML(source: String, range: NSRange) {
            apply(pattern: #"</?[A-Za-z][A-Za-z0-9:-]*"#, color: roleColor(.keyword), source: source, range: range)
            apply(pattern: #"\s[A-Za-z_:][-A-Za-z0-9_:.]*="#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"<!--[\s\S]*?-->"#, color: roleColor(.warning), source: source, range: range)
        }

        private func applyCSS(source: String, range: NSRange) {
            apply(pattern: #"(^|[}\n])\s*[.#]?[A-Za-z0-9_:-]+\s*(?=[,{])"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"[A-Za-z-]+\s*:"# , color: roleColor(.keyword), source: source, range: range)
            apply(pattern: #"#[0-9A-Fa-f]{3,8}\b|\b\d+(?:px|rem|em|%|vh|vw)\b"#, color: roleColor(.number), source: source, range: range)
            apply(pattern: #"/\*[\s\S]*?\*/"#, color: roleColor(.warning), source: source, range: range)
        }

        private func applyCode(source: String, range: NSRange, keywords: String) {
            apply(pattern: "\\b(\(keywords))\\b", color: roleColor(.keyword), source: source, range: range)
            apply(pattern: #"\b[A-Z][A-Za-z0-9_]*\b"#, color: roleColor(.type), source: source, range: range)
            apply(pattern: #"//.*$"#, color: roleColor(.warning), source: source, range: range, options: [.anchorsMatchLines])
        }

        private func apply(
            pattern: String,
            color: NSColor,
            source: String,
            range: NSRange,
            options: NSRegularExpression.Options = []
        ) {
            let cacheKey = "\(options.rawValue)|\(pattern)"
            let regex: NSRegularExpression
            if let cached = regexCache[cacheKey] {
                regex = cached
            } else {
                guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else { return }
                regexCache[cacheKey] = compiled
                regex = compiled
            }

            var matches: [NSRange] = []
            regex.enumerateMatches(in: source, range: range) { match, _, _ in
                guard let range = match?.range else { return }
                matches.append(range)
            }
            highlightRules.append(SyntaxHighlightRule(regex: regex, color: color, matches: matches))
        }

        private func paint(in storage: NSTextStorage, range: NSRange) {
            guard range.length > 0 else { return }
            // Resolve overlapping regex passes first. Writing final runs in document order avoids
            // repeatedly splitting and walking TextKit's attribute runs in a dense document.
            var colors = [UInt8](repeating: 0, count: range.length)
            colors.withUnsafeMutableBufferPointer { indices in
                guard let base = indices.baseAddress else { return }
                for (index, rule) in highlightRules.enumerated() {
                    rule.forEachMatch(intersecting: range) { match in
                        base.advanced(by: match.location - range.location).update(repeating: UInt8(index + 1), count: match.length)
                    }
                }
            }
            storage.beginEditing()
            storage.setAttributes(baseAttributes, range: range)
            var start = 0
            while start < colors.count {
                let color = colors[start]
                var end = start + 1
                while end < colors.count && colors[end] == color { end += 1 }
                if color > 0 {
                    storage.addAttribute(.foregroundColor, value: highlightRules[Int(color) - 1].color,
                                         range: NSRange(location: range.location + start, length: end - start))
                }
                start = end
            }
            storage.endEditing()
        }

        private func roleColor(_ role: SyntaxToken.Role) -> NSColor {
            switch role {
            case .plain:
                NSColor(hex: theme.foreground, fallback: .white)
            case .keyword:
                NSColor(hex: theme.keyword, fallback: .systemTeal)
            case .type:
                NSColor(hex: theme.type, fallback: .systemGreen)
            case .string:
                NSColor(hex: theme.string, fallback: .systemYellow)
            case .number:
                NSColor(hex: theme.number, fallback: .systemCyan)
            case .warning:
                NSColor(hex: theme.warning, fallback: .systemRed)
            }
        }

        private func restore(_ selectedRanges: [NSValue], in textView: NSTextView) {
            let length = (textView.string as NSString).length
            let safeRanges = selectedRanges.compactMap { value -> NSValue? in
                let range = value.rangeValue
                guard range.location <= length else {
                    return nil
                }
                let safeLength = min(range.length, length - range.location)
                return NSValue(range: NSRange(location: range.location, length: safeLength))
            }

            if !safeRanges.isEmpty {
                textView.selectedRanges = safeRanges
            }
        }
    }
}
