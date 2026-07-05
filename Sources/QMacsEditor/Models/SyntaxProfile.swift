import Foundation

struct SyntaxProfile: Hashable, Identifiable {
    var id: String
    var title: String
    var description: String
    var sample: [SyntaxToken]

    static let automatic = SyntaxProfile(
        id: "auto",
        title: "Auto",
        description: "Use the selected buffer kind.",
        sample: [
            SyntaxToken("auto", role: .keyword),
            SyntaxToken(" buffer", role: .plain),
            SyntaxToken(" mode", role: .type)
        ]
    )

    static let plain = SyntaxProfile(
        id: "plain",
        title: "Plain Text",
        description: "Unstructured notes and operational text.",
        sample: [
            SyntaxToken("encrypted local note", role: .plain)
        ]
    )

    static let markdown = SyntaxProfile(
        id: "markdown",
        title: "Markdown",
        description: "Headings, lists, links, and knowledge maps.",
        sample: [
            SyntaxToken("#", role: .keyword),
            SyntaxToken(" Mobilization", role: .plain),
            SyntaxToken(" [vault]", role: .string)
        ]
    )

    static let lisp = SyntaxProfile(
        id: "lisp",
        title: "Lisp",
        description: "Programmable buffer queries.",
        sample: [
            SyntaxToken("(", role: .plain),
            SyntaxToken("find-tag", role: .keyword),
            SyntaxToken(" \"pqc\"", role: .string),
            SyntaxToken(")", role: .plain)
        ]
    )

    static let rqmod = SyntaxProfile(
        id: "rqmod",
        title: "RQmod",
        description: "Post-quantum risk models and evidence outputs.",
        sample: [
            SyntaxToken("audit", role: .keyword),
            SyntaxToken(" \"vault\"", role: .string),
            SyntaxToken(" { ", role: .plain),
            SyntaxToken("qars_ni", role: .type),
            SyntaxToken(" 96", role: .number),
            SyntaxToken("mo", role: .plain),
            SyntaxToken(" }", role: .plain)
        ]
    )

    static let json = SyntaxProfile(
        id: "json",
        title: "JSON",
        description: "Objects, arrays, strings, numbers, and literals.",
        sample: [
            SyntaxToken("{", role: .type),
            SyntaxToken("\"name\"", role: .string),
            SyntaxToken(": ", role: .plain),
            SyntaxToken("true", role: .keyword),
            SyntaxToken("}", role: .type)
        ]
    )

    static let yaml = SyntaxProfile(
        id: "yaml",
        title: "YAML",
        description: "Configuration maps, lists, anchors, and scalars.",
        sample: [
            SyntaxToken("service", role: .keyword),
            SyntaxToken(": ", role: .plain),
            SyntaxToken("qmacs", role: .string)
        ]
    )

    static let toml = SyntaxProfile(
        id: "toml",
        title: "TOML",
        description: "Tables, keys, strings, numbers, and booleans.",
        sample: [
            SyntaxToken("[vault]", role: .type),
            SyntaxToken(" enabled", role: .keyword),
            SyntaxToken(" = true", role: .plain)
        ]
    )

    static let swift = SyntaxProfile(
        id: "swift",
        title: "Swift",
        description: "Swift keywords, declarations, strings, and comments.",
        sample: [
            SyntaxToken("struct", role: .keyword),
            SyntaxToken(" Buffer", role: .type),
            SyntaxToken(" { }", role: .plain)
        ]
    )

    static let rust = SyntaxProfile(
        id: "rust",
        title: "Rust",
        description: "Rust ownership-oriented code and declarations.",
        sample: [
            SyntaxToken("fn", role: .keyword),
            SyntaxToken(" encrypt", role: .type),
            SyntaxToken("()", role: .plain)
        ]
    )

    static let javascript = SyntaxProfile(
        id: "javascript",
        title: "JavaScript/TS",
        description: "JavaScript and TypeScript code.",
        sample: [
            SyntaxToken("const", role: .keyword),
            SyntaxToken(" app", role: .type),
            SyntaxToken(" = {}", role: .plain)
        ]
    )

    static let python = SyntaxProfile(
        id: "python",
        title: "Python",
        description: "Python functions, classes, imports, and comments.",
        sample: [
            SyntaxToken("def", role: .keyword),
            SyntaxToken(" audit", role: .type),
            SyntaxToken("():", role: .plain)
        ]
    )

    static let shell = SyntaxProfile(
        id: "shell",
        title: "Shell",
        description: "Shell commands, variables, and flags.",
        sample: [
            SyntaxToken("export", role: .keyword),
            SyntaxToken(" QMACS", role: .type),
            SyntaxToken("=1", role: .number)
        ]
    )

    static let sql = SyntaxProfile(
        id: "sql",
        title: "SQL",
        description: "SQL queries and schema statements.",
        sample: [
            SyntaxToken("SELECT", role: .keyword),
            SyntaxToken(" * ", role: .plain),
            SyntaxToken("FROM", role: .keyword)
        ]
    )

    static let html = SyntaxProfile(
        id: "html",
        title: "HTML",
        description: "HTML tags, attributes, and entities.",
        sample: [
            SyntaxToken("<", role: .plain),
            SyntaxToken("section", role: .keyword),
            SyntaxToken(">", role: .plain)
        ]
    )

    static let css = SyntaxProfile(
        id: "css",
        title: "CSS",
        description: "CSS selectors, properties, values, and units.",
        sample: [
            SyntaxToken(".editor", role: .type),
            SyntaxToken(" color", role: .keyword),
            SyntaxToken(": #fff", role: .string)
        ]
    )

    static let builtIns = [
        automatic,
        plain,
        markdown,
        lisp,
        rqmod,
        json,
        yaml,
        toml,
        swift,
        rust,
        javascript,
        python,
        shell,
        sql,
        html,
        css
    ]

    static func inferred(for kind: BufferKind) -> SyntaxProfile {
        switch kind {
        case .note:
            markdown
        case .dashboard:
            markdown
        case .lisp:
            lisp
        case .rqmod:
            rqmod
        case .terminal:
            shell
        }
    }

    static func inferred(for buffer: EditorBuffer) -> SyntaxProfile {
        if let sourcePath = buffer.sourcePath {
            let fileExtension = URL(fileURLWithPath: sourcePath).pathExtension
            let profile = inferred(fromFileExtension: fileExtension)
            if profile.id != plain.id {
                return profile
            }
        }
        let titleExtension = URL(fileURLWithPath: buffer.title).pathExtension
        let profile = inferred(fromFileExtension: titleExtension)
        return profile.id == plain.id ? inferred(for: buffer.kind) : profile
    }

    static func inferred(fromFileExtension fileExtension: String) -> SyntaxProfile {
        switch fileExtension.lowercased() {
        case "md", "markdown", "qnote", "qdashboard":
            markdown
        case "lisp", "el", "scm", "qlisp":
            lisp
        case "rqmod":
            rqmod
        case "json", "jsonc":
            json
        case "yaml", "yml":
            yaml
        case "toml":
            toml
        case "swift":
            swift
        case "rs":
            rust
        case "js", "jsx", "mjs", "cjs", "ts", "tsx":
            javascript
        case "py", "pyw":
            python
        case "sh", "bash", "zsh", "fish", "command", "qterminal", "log":
            shell
        case "sql":
            sql
        case "html", "htm", "xml", "svg":
            html
        case "css", "scss", "sass", "less":
            css
        default:
            plain
        }
    }
}

struct SyntaxToken: Hashable, Identifiable {
    enum Role: Hashable {
        case plain
        case keyword
        case type
        case string
        case number
        case warning
    }

    var id = UUID()
    var value: String
    var role: Role

    init(_ value: String, role: Role) {
        self.value = value
        self.role = role
    }
}
