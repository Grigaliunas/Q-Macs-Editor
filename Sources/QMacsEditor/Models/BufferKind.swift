import Foundation

enum BufferKind: String, CaseIterable, Codable, Identifiable {
    case note
    case dashboard
    case lisp
    case rqmod
    case terminal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .note:
            "Note"
        case .dashboard:
            "Dashboard"
        case .lisp:
            "Lisp"
        case .rqmod:
            "RQmod"
        case .terminal:
            "Terminal"
        }
    }

    var systemImage: String {
        switch self {
        case .note:
            "doc.text"
        case .dashboard:
            "chart.bar.doc.horizontal"
        case .lisp:
            "function"
        case .rqmod:
            "curlybraces"
        case .terminal:
            "terminal"
        }
    }

    var preferredFileExtension: String {
        switch self {
        case .note:
            "md"
        case .dashboard:
            "qdashboard"
        case .lisp:
            "qlisp"
        case .rqmod:
            "rqmod"
        case .terminal:
            "qterminal"
        }
    }

    var fileExtensionLabel: String {
        ".\(preferredFileExtension)"
    }

    var defaultFileName: String {
        self == .note ? "Untitled.md" : "Untitled \(title).\(preferredFileExtension)"
    }

    var defaultTitle: String {
        "Untitled \(title)"
    }

    var defaultTags: [String] {
        switch self {
        case .note:
            ["note", "draft"]
        case .dashboard:
            ["dashboard"]
        case .lisp:
            ["lisp", "automation"]
        case .rqmod:
            ["rqmod", "audit"]
        case .terminal:
            ["terminal", "log"]
        }
    }

    static func inferred(fromFileExtension fileExtension: String) -> BufferKind {
        switch fileExtension.lowercased() {
        case "qdashboard", "qboard", "dashboard":
            .dashboard
        case "qlisp", "lisp", "el", "scm":
            .lisp
        case "rqmod":
            .rqmod
        case "qterminal", "qterm", "terminal", "term", "log", "sh":
            .terminal
        case "qnote", "md", "markdown", "txt", "text":
            .note
        default:
            .note
        }
    }
}
