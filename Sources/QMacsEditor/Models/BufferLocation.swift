import Foundation

enum BufferLocation: String, CaseIterable, Codable, Identifiable {
    case file
    case vault

    var id: String { rawValue }

    var title: String {
        switch self {
        case .file:
            "Files"
        case .vault:
            "Vault"
        }
    }

    var systemImage: String {
        switch self {
        case .file:
            "doc.text"
        case .vault:
            "externaldrive.badge.lock"
        }
    }
}
