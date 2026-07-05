import Foundation

struct VaultFile: Codable, Hashable {
    var version: Int
    var metadata: VaultMetadata
    var payloadEnvelope: String

    static func create(metadata: VaultMetadata, payloadEnvelope: String) -> VaultFile {
        VaultFile(version: 1, metadata: metadata, payloadEnvelope: payloadEnvelope)
    }
}
