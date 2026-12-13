import Foundation

enum BufferTextEncoding: String, Hashable, CaseIterable {
    case utf8, utf16LittleEndian, utf16BigEndian, utf32LittleEndian, utf32BigEndian

    var foundationEncoding: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16LittleEndian: .utf16LittleEndian
        case .utf16BigEndian: .utf16BigEndian
        case .utf32LittleEndian: .utf32LittleEndian
        case .utf32BigEndian: .utf32BigEndian
        }
    }

    var byteOrderMark: Data {
        switch self {
        case .utf8: Data([0xEF, 0xBB, 0xBF])
        case .utf16LittleEndian: Data([0xFF, 0xFE])
        case .utf16BigEndian: Data([0xFE, 0xFF])
        case .utf32LittleEndian: Data([0xFF, 0xFE, 0x00, 0x00])
        case .utf32BigEndian: Data([0x00, 0x00, 0xFE, 0xFF])
        }
    }
}

struct EditorBuffer: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var body: String
    var kind: BufferKind
    var location: BufferLocation
    var tags: [String]
    var updatedAt: Date
    var encryptedSnapshot: String?
    var sourcePath: String?

    // File-session state is deliberately excluded from vault JSON and preferences.
    var diskSignature: String? = nil
    var fileEncoding: BufferTextEncoding = .utf8
    var hasByteOrderMark = false
    var sourceBookmark: Data? = nil

    init(
        id: String = UUID().uuidString,
        title: String,
        body: String,
        kind: BufferKind = .note,
        location: BufferLocation = .file,
        tags: [String] = [],
        updatedAt: Date = .now,
        encryptedSnapshot: String? = nil,
        sourcePath: String? = nil,
        diskSignature: String? = nil,
        fileEncoding: BufferTextEncoding = .utf8,
        hasByteOrderMark: Bool = false,
        sourceBookmark: Data? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.kind = kind
        self.location = location
        self.tags = tags
        self.updatedAt = updatedAt
        self.encryptedSnapshot = encryptedSnapshot
        self.sourcePath = sourcePath
        self.diskSignature = diskSignature
        self.fileEncoding = fileEncoding
        self.hasByteOrderMark = hasByteOrderMark
        self.sourceBookmark = sourceBookmark
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case body
        case kind
        case location
        case tags
        case updatedAt
        case encryptedSnapshot
        case sourcePath
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decode(String.self, forKey: .body)
        kind = try container.decode(BufferKind.self, forKey: .kind)
        location = try container.decodeIfPresent(BufferLocation.self, forKey: .location) ?? .file
        tags = try container.decode([String].self, forKey: .tags)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        encryptedSnapshot = try container.decodeIfPresent(String.self, forKey: .encryptedSnapshot)
        sourcePath = try container.decodeIfPresent(String.self, forKey: .sourcePath)
    }
}
