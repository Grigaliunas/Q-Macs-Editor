import Foundation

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

    init(
        id: String = UUID().uuidString,
        title: String,
        body: String,
        kind: BufferKind = .note,
        location: BufferLocation = .file,
        tags: [String] = [],
        updatedAt: Date = .now,
        encryptedSnapshot: String? = nil,
        sourcePath: String? = nil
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
