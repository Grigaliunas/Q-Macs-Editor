import Foundation

enum VaultMFAAccessError: LocalizedError {
    case codeRequired(String)
    case invalidCode
    case missingSecret

    var errorDescription: String? {
        switch self {
        case .codeRequired(let prompt):
            "\(prompt) required"
        case .invalidCode:
            "Invalid MFA code"
        case .missingSecret:
            "Vault MFA configuration is incomplete"
        }
    }
}

struct FileVaultService {
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".qmacs", isDirectory: true)
    }

    func vaultURL(in directory: URL) -> URL {
        directory.appendingPathComponent("vault.qmacs", isDirectory: false)
    }

    @discardableResult
    func save(
        buffers: [EditorBuffer],
        password: String,
        directory: URL,
        metadata existingMetadata: VaultMetadata? = nil
    ) throws -> VaultMetadata {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(buffers)
        guard let plaintext = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let payloadEnvelope = try QMacsCoreBridge.encrypt(plaintext: plaintext, password: password)
        var metadata: VaultMetadata
        if let existingMetadata {
            metadata = existingMetadata
        } else {
            metadata = VaultMetadata.create(
                passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password)
            )
        }
        metadata.updatedAt = .now
        let vaultFile = VaultFile.create(metadata: metadata, payloadEnvelope: payloadEnvelope)
        let vaultURL = vaultURL(in: directory)
        let vaultData = try encoder.encode(vaultFile)
        try vaultData.write(to: vaultURL, options: .atomic)
        return metadata
    }

    func load(
        password: String,
        mfaCode: String,
        directory: URL
    ) throws -> (buffers: [EditorBuffer], metadata: VaultMetadata?) {
        let vaultURL = vaultURL(in: directory)
        let vaultData = try Data(contentsOf: vaultURL)
        let payloadEnvelope: String
        let metadata: VaultMetadata?

        if let vaultFile = try? decoder.decode(VaultFile.self, from: vaultData) {
            try QMacsCoreBridge.verifyPassword(
                verifier: vaultFile.metadata.passwordVerifier,
                password: password
            )
            try verifyMFA(vaultFile.metadata.mfa, password: password, code: mfaCode)
            payloadEnvelope = vaultFile.payloadEnvelope
            metadata = vaultFile.metadata
        } else {
            guard let legacyEnvelope = String(data: vaultData, encoding: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            payloadEnvelope = legacyEnvelope
            metadata = nil
        }

        let plaintext = try QMacsCoreBridge.decrypt(envelope: payloadEnvelope, password: password)
        guard let data = plaintext.data(using: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let buffers = try decoder.decode([EditorBuffer].self, from: data).map { buffer in
            var vaultBuffer = buffer
            vaultBuffer.location = .vault
            return vaultBuffer
        }
        return (buffers, metadata)
    }

    func readMetadata(directory: URL) -> VaultMetadata? {
        let vaultURL = vaultURL(in: directory)
        guard
            let vaultData = try? Data(contentsOf: vaultURL),
            let vaultFile = try? decoder.decode(VaultFile.self, from: vaultData)
        else {
            return nil
        }
        return vaultFile.metadata
    }

    func exists(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: vaultURL(in: directory).path)
    }

    private func verifyMFA(
        _ mfa: VaultMFAConfiguration,
        password: String,
        code: String
    ) throws {
        switch mfa.method {
        case .none:
            return
        case .totp:
            let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedCode.isEmpty else {
                throw VaultMFAAccessError.codeRequired("TOTP code")
            }
            guard let envelope = mfa.totpSecretEnvelope else {
                throw VaultMFAAccessError.missingSecret
            }
            let secret = try QMacsCoreBridge.decryptMFASecret(envelope: envelope, password: password)
            guard TOTP.validate(code: normalizedCode, secret: secret) else {
                throw VaultMFAAccessError.invalidCode
            }
        case .securityKey:
            let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedCode.isEmpty else {
                throw VaultMFAAccessError.codeRequired("Security key code")
            }
            guard let verifier = mfa.securityKeyVerifier else {
                throw VaultMFAAccessError.missingSecret
            }
            try QMacsCoreBridge.verifyPassword(verifier: verifier, password: normalizedCode)
        }
    }
}
