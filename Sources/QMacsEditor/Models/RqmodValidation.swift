import Foundation

struct RqmodValidation: Decodable, Equatable {
    var valid: Bool
    var auditName: String?
    var sections: [String]
    var outputs: [String]
    var artifacts: [String]
    var warnings: [String]

    static let empty = RqmodValidation(
        valid: false,
        auditName: nil,
        sections: [],
        outputs: [],
        artifacts: [],
        warnings: []
    )
}
