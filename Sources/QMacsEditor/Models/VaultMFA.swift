import Foundation

enum VaultMFAMethod: String, CaseIterable, Codable, Identifiable {
    case none
    case totp
    case securityKey

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none:
            "None"
        case .totp:
            "TOTP"
        case .securityKey:
            "Static Key Code"
        }
    }

    var detail: String {
        switch self {
        case .none:
            "Master password only"
        case .totp:
            "Supplemental local authenticator code check"
        case .securityKey:
            "YubiKey static slot or key code"
        }
    }
}

struct VaultMFAConfiguration: Codable, Hashable {
    var method: VaultMFAMethod
    var label: String
    var createdAt: Date
    var updatedAt: Date
    var totpSecretEnvelope: String?
    var securityKeyVerifier: String?

    var isEnabled: Bool {
        method != .none
    }

    static let none = VaultMFAConfiguration(
        method: .none,
        label: "None",
        createdAt: .now,
        updatedAt: .now,
        totpSecretEnvelope: nil,
        securityKeyVerifier: nil
    )

    static func totp(secretEnvelope: String) -> VaultMFAConfiguration {
        VaultMFAConfiguration(
            method: .totp,
            label: "TOTP",
            createdAt: .now,
            updatedAt: .now,
            totpSecretEnvelope: secretEnvelope,
            securityKeyVerifier: nil
        )
    }

    static func securityKey(verifier: String) -> VaultMFAConfiguration {
        VaultMFAConfiguration(
            method: .securityKey,
            label: "Security Key",
            createdAt: .now,
            updatedAt: .now,
            totpSecretEnvelope: nil,
            securityKeyVerifier: verifier
        )
    }
}
