import AppKit
import SwiftUI

struct SyntaxTextView: NSViewRepresentable {
    @Binding var text: String
    let theme: EditorTheme
    let syntax: SyntaxProfile
    var isEditable = true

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

        context.coordinator.update(textView: textView, text: text, theme: theme, syntax: syntax, isEditable: isEditable)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding private var text: String
        private var theme = EditorTheme.qMacs
        private var syntax = SyntaxProfile.plain
        private var lastSignature = ""
        private var isApplying = false

        init(text: Binding<String>) {
            _text = text
        }

        func update(textView: NSTextView, text: String, theme: EditorTheme, syntax: SyntaxProfile, isEditable: Bool) {
            self.theme = theme
            self.syntax = syntax

            configure(textView, isEditable: isEditable)

            let selectedRanges = textView.selectedRanges
            if textView.string != text {
                isApplying = true
                textView.string = text
                isApplying = false
            }

            let signature = "\(theme.signature)|\(syntax.id)|\(textView.string)"
            if signature != lastSignature {
                applyHighlighting(to: textView)
                restore(selectedRanges, in: textView)
                lastSignature = signature
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplying, let textView = notification.object as? NSTextView else {
                return
            }

            let selectedRanges = textView.selectedRanges
            text = textView.string
            applyHighlighting(to: textView)
            restore(selectedRanges, in: textView)
            lastSignature = "\(theme.signature)|\(syntax.id)|\(textView.string)"
        }

        private func configure(_ textView: NSTextView, isEditable: Bool) {
            textView.isEditable = isEditable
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

            let source = textView.string as NSString
            let fullRange = NSRange(location: 0, length: source.length)

            storage.beginEditing()
            storage.setAttributes(baseAttributes, range: fullRange)

            switch syntax.id {
            case SyntaxProfile.markdown.id:
                applyMarkdown(in: storage, source: source, range: fullRange)
            case SyntaxProfile.lisp.id:
                applyLisp(in: storage, source: source, range: fullRange)
            case SyntaxProfile.rqmod.id:
                applyRqmod(in: storage, source: source, range: fullRange)
            case SyntaxProfile.json.id:
                applyJson(in: storage, source: source, range: fullRange)
            case SyntaxProfile.yaml.id:
                applyYaml(in: storage, source: source, range: fullRange)
            case SyntaxProfile.toml.id:
                applyToml(in: storage, source: source, range: fullRange)
            case SyntaxProfile.swift.id:
                applySwift(in: storage, source: source, range: fullRange)
            case SyntaxProfile.rust.id:
                applyRust(in: storage, source: source, range: fullRange)
            case SyntaxProfile.javascript.id:
                applyJavaScript(in: storage, source: source, range: fullRange)
            case SyntaxProfile.python.id:
                applyPython(in: storage, source: source, range: fullRange)
            case SyntaxProfile.shell.id:
                applyShell(in: storage, source: source, range: fullRange)
            case SyntaxProfile.sql.id:
                applySQL(in: storage, source: source, range: fullRange)
            case SyntaxProfile.html.id:
                applyHTML(in: storage, source: source, range: fullRange)
            case SyntaxProfile.css.id:
                applyCSS(in: storage, source: source, range: fullRange)
            default:
                break
            }

            apply(pattern: #"\b\d+(?:\.\d+)?(?:mo|y|d)?\b"#, color: roleColor(.number), storage: storage, source: source, range: fullRange)
            apply(pattern: #""(?:\\.|[^"\\])*""#, color: roleColor(.string), storage: storage, source: source, range: fullRange)
            apply(pattern: #"(?i)\b(TODO|FIXME|WARNING|WARN)\b"#, color: roleColor(.warning), storage: storage, source: source, range: fullRange)

            storage.endEditing()
            textView.typingAttributes = baseAttributes
        }

        private func applyMarkdown(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"^#{1,6}\s.*$"#, color: roleColor(.keyword), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"`[^`]+`"#, color: roleColor(.string), storage: storage, source: source, range: range)
            apply(pattern: #"\[[^\]]+\]"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"\([^)]+\)"#, color: roleColor(.string), storage: storage, source: source, range: range)
            apply(pattern: #"(\*\*|__)[^*_]+(\*\*|__)"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"^\s*>.*$"#, color: roleColor(.string), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"^\s*[-*+]\s"#, color: roleColor(.keyword), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyLisp(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"\b(def|defun|lambda|let|let\*|if|cond|loop|progn|quote|setq|count-buffers|list-titles|find-tag|word-count)\b"#, color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: #";.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"[()]"#, color: roleColor(.type), storage: storage, source: source, range: range)
        }

        private func applyRqmod(in storage: NSTextStorage, source: NSString, range: NSRange) {
            let keywords = #"audit|targets|layers|transit|use|rest|score|mosca|backend|provider|emit|max_width|output|formats|theme"#
            let types = #"qars_ni|quantum|tls|ssh|certs|openssl|jwt|runtime|vault|backups|kms|json|cbom|qasm|qasm2|spinqit"#
            apply(pattern: "\\b(\(keywords))\\b", color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: "\\b(\(types))\\b", color: roleColor(.type), storage: storage, source: source, range: range)
        }

        private func applyJson(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #""[^"\\]*(?:\\.[^"\\]*)*"\s*:"# , color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: #"\b(true|false|null)\b"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"[{}\[\],:]"#, color: roleColor(.type), storage: storage, source: source, range: range)
        }

        private func applyYaml(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"^\s*[A-Za-z0-9_.-]+\s*:"#, color: roleColor(.keyword), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"^\s*-\s"#, color: roleColor(.type), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"\b(true|false|null|yes|no|on|off)\b"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"#.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyToml(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"^\s*\[[^\]]+\]"#, color: roleColor(.type), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"^\s*[A-Za-z0-9_.-]+\s*="#, color: roleColor(.keyword), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
            apply(pattern: #"\b(true|false)\b"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"#.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applySwift(in storage: NSTextStorage, source: NSString, range: NSRange) {
            applyCode(in: storage, source: source, range: range, keywords: "actor|associatedtype|case|class|defer|enum|extension|for|func|guard|if|import|in|init|let|private|protocol|public|return|self|static|struct|switch|throw|throws|try|var|while")
        }

        private func applyRust(in storage: NSTextStorage, source: NSString, range: NSRange) {
            applyCode(in: storage, source: source, range: range, keywords: "as|async|await|crate|enum|fn|for|impl|in|let|loop|match|mod|move|mut|pub|ref|return|self|Self|struct|trait|type|unsafe|use|where|while")
        }

        private func applyJavaScript(in storage: NSTextStorage, source: NSString, range: NSRange) {
            applyCode(in: storage, source: source, range: range, keywords: "async|await|break|case|catch|class|const|continue|default|else|export|extends|finally|for|from|function|if|import|interface|let|new|return|switch|throw|try|type|var|while|yield")
        }

        private func applyPython(in storage: NSTextStorage, source: NSString, range: NSRange) {
            applyCode(in: storage, source: source, range: range, keywords: "and|as|assert|async|await|break|class|continue|def|elif|else|except|False|finally|for|from|if|import|in|is|lambda|None|not|or|pass|raise|return|True|try|while|with|yield")
            apply(pattern: #"#.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyShell(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"\b(alias|case|cd|do|done|echo|elif|else|esac|export|fi|for|function|if|in|local|read|return|set|then|while)\b"#, color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: #"\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]+\}"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"(^|\s)-{1,2}[A-Za-z0-9][A-Za-z0-9-]*"#, color: roleColor(.number), storage: storage, source: source, range: range)
            apply(pattern: #"#.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applySQL(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"\b(ALTER|AND|AS|BEGIN|BY|CREATE|DELETE|DROP|FROM|GROUP|HAVING|INSERT|INTO|JOIN|KEY|LEFT|LIMIT|NOT|NULL|ON|OR|ORDER|PRIMARY|RIGHT|SELECT|SET|TABLE|UPDATE|VALUES|WHERE)\b"#, color: roleColor(.keyword), storage: storage, source: source, range: range, options: [.caseInsensitive])
            apply(pattern: #"--.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func applyHTML(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"</?[A-Za-z][A-Za-z0-9:-]*"#, color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: #"\s[A-Za-z_:][-A-Za-z0-9_:.]*="#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"<!--[\s\S]*?-->"#, color: roleColor(.warning), storage: storage, source: source, range: range)
        }

        private func applyCSS(in storage: NSTextStorage, source: NSString, range: NSRange) {
            apply(pattern: #"(^|[}\n])\s*[.#]?[A-Za-z0-9_:-]+\s*(?=[,{])"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"[A-Za-z-]+\s*:"# , color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: #"#[0-9A-Fa-f]{3,8}\b|\b\d+(?:px|rem|em|%|vh|vw)\b"#, color: roleColor(.number), storage: storage, source: source, range: range)
            apply(pattern: #"/\*[\s\S]*?\*/"#, color: roleColor(.warning), storage: storage, source: source, range: range)
        }

        private func applyCode(in storage: NSTextStorage, source: NSString, range: NSRange, keywords: String) {
            apply(pattern: "\\b(\(keywords))\\b", color: roleColor(.keyword), storage: storage, source: source, range: range)
            apply(pattern: #"\b[A-Z][A-Za-z0-9_]*\b"#, color: roleColor(.type), storage: storage, source: source, range: range)
            apply(pattern: #"//.*$"#, color: roleColor(.warning), storage: storage, source: source, range: range, options: [.anchorsMatchLines])
        }

        private func apply(
            pattern: String,
            color: NSColor,
            storage: NSTextStorage,
            source: NSString,
            range: NSRange,
            options: NSRegularExpression.Options = []
        ) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
                return
            }

            regex.enumerateMatches(in: source as String, range: range) { match, _, _ in
                guard let matchRange = match?.range, matchRange.location != NSNotFound else {
                    return
                }
                storage.addAttribute(.foregroundColor, value: color, range: matchRange)
            }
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
