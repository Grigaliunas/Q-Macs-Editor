import Foundation

enum EditorSnippet: String, CaseIterable, Identifiable {
    case heading
    case bullet
    case task
    case quote
    case codeBlock
    case timestamp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heading:
            "Heading"
        case .bullet:
            "Bullet"
        case .task:
            "Task"
        case .quote:
            "Quote"
        case .codeBlock:
            "Code"
        case .timestamp:
            "Time"
        }
    }

    var systemImage: String {
        switch self {
        case .heading:
            "textformat.size"
        case .bullet:
            "list.bullet"
        case .task:
            "checklist"
        case .quote:
            "quote.opening"
        case .codeBlock:
            "chevron.left.forwardslash.chevron.right"
        case .timestamp:
            "calendar.badge.clock"
        }
    }

    func text(now: Date = .now) -> String {
        switch self {
        case .heading:
            "\n# Heading\n"
        case .bullet:
            "\n- "
        case .task:
            "\n- [ ] "
        case .quote:
            "\n> "
        case .codeBlock:
            "\n```\n\n```\n"
        case .timestamp:
            "\n\(ISO8601DateFormatter().string(from: now))\n"
        }
    }
}
