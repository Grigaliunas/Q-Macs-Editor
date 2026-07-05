import Foundation

struct VaultMetadata: Codable, Hashable {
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
            version: 1,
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
        next.updatedAt = .now
        next.mfa = nextMFA
        return next
    }

    private enum CodingKeys: String, CodingKey {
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
        version = try container.decode(Int.self, forKey: .version)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        rotationCount = try container.decode(Int.self, forKey: .rotationCount)
        passwordStorage = try container.decode(String.self, forKey: .passwordStorage)
        kdf = try container.decode(String.self, forKey: .kdf)
        symmetric = try container.decode(String.self, forKey: .symmetric)
        verifierAAD = try container.decode(String.self, forKey: .verifierAAD)
        passwordVerifier = try container.decode(String.self, forKey: .passwordVerifier)
        mfa = try container.decodeIfPresent(VaultMFAConfiguration.self, forKey: .mfa) ?? .none
    }
}
