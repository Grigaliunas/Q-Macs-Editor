import Foundation

struct LispContext: Encodable {
    var buffers: [LispContextBuffer]

    static func encoded(for documents: [EditorBuffer]) throws -> String {
        let context = LispContext(buffers: documents.map { LispContextBuffer(title: $0.title, text: $0.body, tags: $0.tags) })
        return String(decoding: try JSONEncoder().encode(context), as: UTF8.self)
    }
}

struct LispContextBuffer: Encodable {
    var title: String
    var text: String
    var tags: [String]
}

enum LispDocumentResult: Equatable {
    case output(String)
    case error(String)
}
