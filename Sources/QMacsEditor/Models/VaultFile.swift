import Foundation

struct VaultFile: Codable, Hashable {
    static let currentVersion = 2
    var version: Int
    var metadata: VaultMetadata
    var payloadEnvelope: String

    static func create(metadata: VaultMetadata, payloadEnvelope: String) -> VaultFile {
        VaultFile(version: currentVersion, metadata: metadata, payloadEnvelope: payloadEnvelope)
    }

    func validate() throws {
        guard version == 1 || version == Self.currentVersion,
              metadata.imageSizeMiB == nil,
              version == metadata.version,
              !payloadEnvelope.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try metadata.validate()
    }
}

// v2 binds the public unlock-gate policy to an authenticated encrypted copy.
// The gate is supplemental: the master password still decrypts this payload.
struct VaultPayload: Codable {
    var buffers: [EditorBuffer]
    var metadata: VaultMetadata
}
