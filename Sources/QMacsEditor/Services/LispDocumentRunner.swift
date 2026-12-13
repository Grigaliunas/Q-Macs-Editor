import Foundation

actor LispDocumentRunner {
    private struct Form {
        let line: Int
        let source: String
    }

    private struct Limit: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let maximumSourceBytes = 256 * 1024
    private static let maximumForms = 128
    private static let maximumContextBytes = 16 * 1024 * 1024
    private static let maximumOutputBytes = 1024 * 1024

    func run(_ source: String, buffers: [EditorBuffer]) -> LispDocumentResult {
        do {
            try Task.checkCancellation()
            guard source.utf8.count <= Self.maximumSourceBytes else { throw Limit(message: "Lisp document exceeds 256 KiB.") }
            let forms = try Self.splitForms(source)
            guard !forms.isEmpty else { return .error("No Lisp expression to run.") }
            var rawBytes = 0
            for buffer in buffers {
                try Task.checkCancellation()
                rawBytes += buffer.title.utf8.count + buffer.body.utf8.count
                for tag in buffer.tags { rawBytes += tag.utf8.count }
                guard rawBytes <= Self.maximumContextBytes else { throw Limit(message: "Lisp workspace context exceeds 16 MiB.") }
            }
            let context = try LispContext.encoded(for: buffers)
            guard context.utf8.count <= Self.maximumContextBytes else { throw Limit(message: "Lisp workspace context exceeds 16 MiB.") }

            var rendered = ""
            var outputBytes = 0
            for (index, form) in forms.enumerated() {
                try Task.checkCancellation()
                let heading = "Form \(index + 1) (line \(form.line))"
                let result: String
                do {
                    result = try QMacsCoreBridge.evalLisp(script: form.source, contextJSON: context)
                } catch {
                    let prefix = rendered.isEmpty ? "" : rendered + "\n\n"
                    let diagnostic = heading + "\n" + error.localizedDescription
                    return .error(prefix.utf8.count + diagnostic.utf8.count <= Self.maximumOutputBytes ? prefix + diagnostic : diagnostic)
                }
                let section = forms.count == 1 ? result : heading + "\n" + (result.isEmpty ? "No output" : result)
                let separator = index == 0 ? "" : "\n\n"
                outputBytes += section.utf8.count + separator.utf8.count
                guard outputBytes <= Self.maximumOutputBytes else { throw Limit(message: "\(heading) exceeds the combined output limit of 1 MiB.") }
                rendered += separator + section
            }
            return .output(rendered)
        } catch { return .error(error.localizedDescription) }
    }

    /// Only find top-level boundaries here. The Rust evaluator parses and validates each form.
    private static func splitForms(_ source: String) throws -> [Form] {
        var forms: [Form] = []
        var current = String.UnicodeScalarView()
        var depth = 0
        var inString = false
        var escaped = false
        var comment = false
        var line = 1
        var startLine = 1
        var precedingCR = false

        func finish() throws {
            guard !current.isEmpty else { return }
            guard forms.count < maximumForms else { throw Limit(message: "Lisp document exceeds 128 top-level forms.") }
            forms.append(Form(line: startLine, source: String(current)))
            current = String.UnicodeScalarView()
        }

        for scalar in source.unicodeScalars {
            let scalarLine = line
            let newline = CharacterSet.newlines.contains(scalar)
            if newline && !(precedingCR && scalar == "\n") { line += 1 }
            precedingCR = scalar == "\r"
            if comment {
                if !newline { continue }
                comment = false
            }
            if inString {
                current.append(scalar)
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" {
                    inString = false
                    if depth == 0 { try finish() }
                }
                continue
            }
            if scalar == ";" {
                if depth == 0 { try finish() }
                comment = true
                continue
            }
            if depth == 0 {
                if scalar.properties.isWhitespace { try finish(); continue }
                if scalar == "(" || scalar == ")" || scalar == "\"" { try finish() }
            }
            if current.isEmpty { startLine = scalarLine }
            current.append(scalar)
            switch scalar {
            case "\"": inString = true
            case "(": depth += 1
            case ")":
                depth = max(0, depth - 1)
                if depth == 0 { try finish() }
            default: break
            }
        }
        try finish()
        return forms
    }
}
