import Foundation

struct LispContext: Encodable {
    var buffers: [LispContextBuffer]
}

struct LispContextBuffer: Encodable {
    var title: String
    var text: String
    var tags: [String]
}
