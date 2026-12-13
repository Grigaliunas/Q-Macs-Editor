import Foundation
import Security

struct MobileGitHubConfiguration: Codable, Equatable, Sendable {
    let owner: String
    let repository: String
    let branch: String
    let path: String

    init(owner: String, repository: String, branch: String, path: String) throws {
        let clean = { (value: String) in value.trimmingCharacters(in: .whitespacesAndNewlines) }
        self.owner = clean(owner)
        self.repository = clean(repository)
        self.branch = clean(branch)
        self.path = clean(path)
        let slug = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.")
        func validName(_ s: String) -> Bool {
            !s.isEmpty && s != "." && s != ".." && s.unicodeScalars.allSatisfy(slug.contains)
        }
        func validPath(_ s: String) -> Bool {
            !s.contains("\\") && s.rangeOfCharacter(from: .controlCharacters) == nil &&
            s.components(separatedBy: "/").allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        }
        guard validName(self.owner), validName(self.repository), validPath(self.branch),
              validPath(self.path), self.path.lowercased().hasSuffix(".qmacs") else {
            throw GitVaultError.configuration
        }
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(owner: fields.decode(String.self, forKey: .owner),
                      repository: fields.decode(String.self, forKey: .repository),
                      branch: fields.decode(String.self, forKey: .branch),
                      path: fields.decode(String.self, forKey: .path))
    }

    fileprivate var account: String { "\(owner.lowercased())/\(repository.lowercased())" }
}

enum GitVaultError: LocalizedError {
    case configuration, tokenMissing, inaccessible, conflict, invalidFile, tooLarge
    case http(Int), keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .configuration: return "Enter a repository owner, repository name, branch, and a relative .qmacs file path."
        case .tokenMissing: return "Add a GitHub access token with Contents write permission for this repository."
        case .inaccessible: return "Check the repository, branch and token access. The branch must already exist."
        case .conflict: return "The repository changed or rejected the update. Your vault has not been overwritten."
        case .invalidFile: return "GitHub returned an invalid vault file."
        case .tooLarge: return "The vault exceeds the 32 MiB limit."
        case .http(let code): return "GitHub returned HTTP \(code). Check the connection, token permissions and branch rules."
        case .keychain(let status): return "The device could not access the GitHub credential (\(status))."
        }
    }
}

enum MobileGitHubCredentials {
    private static func query(_ config: MobileGitHubConfiguration) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "org.qgpl.qmacs.editor.github",
         kSecAttrAccount as String: config.account]
    }

    static func token(for config: MobileGitHubConfiguration) throws -> String? {
        var request = query(config)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data,
              let value = String(data: bytes, encoding: .utf8) else { throw GitVaultError.keychain(status) }
        return value
    }

    static func setToken(_ token: String, for config: MobileGitHubConfiguration) throws {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw GitVaultError.tokenMissing
        }
        let base = query(config)
        let value: [String: Any] = [kSecValueData as String: Data(token.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(base as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(base.merging(value) { _, v in v } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw GitVaultError.keychain(status) }
    }

    static func removeToken(for config: MobileGitHubConfiguration) throws {
        let status = SecItemDelete(query(config) as CFDictionary)
        guard status == errSecItemNotFound || status == errSecSuccess else { throw GitVaultError.keychain(status) }
    }
}
