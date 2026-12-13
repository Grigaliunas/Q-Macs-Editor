import Foundation

struct VaultMetadata: Codable, Hashable {
    // The metadata schema remains v2 inside an authenticated v3 binary image.
    static let currentVersion = 2
    static let imageSizesMiB = [1, 2, 4, 8, 16, 32]
    static let defaultImageSizeMiB = 4
    var imageSizeMiB: Int?
    var version: Int
    var createdAt: Date
    var updatedAt: Date
    var rotationCount: Int
    var passwordStorage: String
    var kdf: String
    var symmetric: String
    var verifierAAD: String
    var passwordVerifier: String
    var mfa: VaultMFAConfiguration
    // This flag is a decoding result, never persisted. A historical v1 file
    // without an explicit gate policy must go through the import flow.
    var requiresExplicitMigration = false

    init(
        version: Int,
        createdAt: Date,
        updatedAt: Date,
        rotationCount: Int,
        passwordStorage: String,
        kdf: String,
        symmetric: String,
        verifierAAD: String,
        passwordVerifier: String,
        mfa: VaultMFAConfiguration
    ) {
        self.version = version
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.rotationCount = rotationCount
        self.passwordStorage = passwordStorage
        self.kdf = kdf
        self.symmetric = symmetric
        self.verifierAAD = verifierAAD
        self.passwordVerifier = passwordVerifier
        self.mfa = mfa
    }

    static func create(
        passwordVerifier: String,
        mfa: VaultMFAConfiguration = .none
    ) -> VaultMetadata {
        VaultMetadata(
            version: currentVersion,
            createdAt: .now,
            updatedAt: .now,
            rotationCount: 0,
            passwordStorage: "none; encrypted verifier only",
            kdf: "Argon2id(m=64MiB,t=3,p=1)",
            symmetric: "XChaCha20-Poly1305",
            verifierAAD: "qmacs-master-password-verifier-v1",
            passwordVerifier: passwordVerifier,
            mfa: mfa
        )
    }

    func rotating(
        to passwordVerifier: String,
        mfa nextMFA: VaultMFAConfiguration? = nil
    ) -> VaultMetadata {
        var next = self
        next.version = Self.currentVersion
        next.requiresExplicitMigration = false
        next.updatedAt = .now
        next.rotationCount += 1
        next.passwordVerifier = passwordVerifier
        if let nextMFA {
            next.mfa = nextMFA
        }
        return next
    }

    func updatingMFA(_ nextMFA: VaultMFAConfiguration) -> VaultMetadata {
        var next = self
        next.version = Self.currentVersion
        next.requiresExplicitMigration = false
        next.updatedAt = .now
        next.mfa = nextMFA
        return next
    }

    func upgraded() -> VaultMetadata {
        var next = self
        next.version = Self.currentVersion
        next.requiresExplicitMigration = false
        return next
    }

    func validate() throws {
        if let imageSizeMiB {
            guard version == Self.currentVersion, Self.imageSizesMiB.contains(imageSizeMiB) else {
                throw VaultFormatError.unsupportedFormat
            }
        }
        guard version == 1 || version == Self.currentVersion,
              rotationCount >= 0,
              passwordStorage == "none; encrypted verifier only",
              kdf == "Argon2id(m=64MiB,t=3,p=1)",
              symmetric == "XChaCha20-Poly1305",
              verifierAAD == "qmacs-master-password-verifier-v1",
              !passwordVerifier.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        switch mfa.method {
        case .none:
            guard mfa.totpSecretEnvelope == nil, mfa.securityKeyVerifier == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        case .totp:
            guard let envelope = mfa.totpSecretEnvelope, !envelope.isEmpty,
                  mfa.securityKeyVerifier == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        case .securityKey:
            guard let verifier = mfa.securityKeyVerifier, !verifier.isEmpty,
                  mfa.totpSecretEnvelope == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case imageSizeMiB
        case version
        case createdAt
        case updatedAt
        case rotationCount
        case passwordStorage
        case kdf
        case symmetric
        case verifierAAD
        case passwordVerifier
        case mfa
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imageSizeMiB = try container.decodeIfPresent(Int.self, forKey: .imageSizeMiB)
        version = try container.decode(Int.self, forKey: .version)
        guard version == 1 || version == Self.currentVersion else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: container, debugDescription: "Unsupported vault metadata version.")
        }
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        rotationCount = try container.decode(Int.self, forKey: .rotationCount)
        passwordStorage = try container.decode(String.self, forKey: .passwordStorage)
        kdf = try container.decode(String.self, forKey: .kdf)
        symmetric = try container.decode(String.self, forKey: .symmetric)
        verifierAAD = try container.decode(String.self, forKey: .verifierAAD)
        passwordVerifier = try container.decode(String.self, forKey: .passwordVerifier)
        if version == Self.currentVersion {
            mfa = try container.decode(VaultMFAConfiguration.self, forKey: .mfa)
        } else if container.contains(.mfa) {
            mfa = try container.decode(VaultMFAConfiguration.self, forKey: .mfa)
        } else {
            mfa = .none
            requiresExplicitMigration = true
        }
        try validate()
    }
}
