import Foundation

/// Serializes vault IO and memory-hard cryptography away from the UI actor.
actor VaultIO {
    private let service = FileVaultService()

    func load(password: String, code: String, directory: URL, allowLegacyMigration: Bool = false, validateLocation: (@Sendable () throws -> Void)? = nil) throws -> (buffers: [EditorBuffer], metadata: VaultMetadata?, revision: VaultRevision) {
        try service.load(password: password, mfaCode: code, directory: directory, allowLegacyMigration: allowLegacyMigration, validateLocation: validateLocation)
    }

    func save(buffers: [EditorBuffer], password: String, directory: URL, metadata: VaultMetadata?, expectedRevision: VaultRevision? = nil, validateLocation: (@Sendable () throws -> Void)? = nil) throws -> (metadata: VaultMetadata, revision: VaultRevision) {
        try service.save(buffers: buffers, password: password, directory: directory, metadata: metadata, expectedRevision: expectedRevision, validateLocation: validateLocation)
    }

    func readMetadata(directory: URL) -> VaultMetadata? {
        service.readMetadata(directory: directory, coordinated: true)
    }

    func authenticate(password: String, code: String, metadata: VaultMetadata) throws {
        try service.authenticate(password: password, code: code, metadata: metadata)
    }

    func saveRecoveryCopy(buffers: [EditorBuffer], password: String, metadata: VaultMetadata, in directory: URL) throws -> URL {
        try service.saveRecoveryCopy(buffers: buffers, password: password, metadata: metadata, in: directory)
    }

    func encrypt(_ text: String, password: String) throws -> String {
        try QMacsCoreBridge.encrypt(plaintext: text, password: password)
    }

    func decrypt(_ envelope: String, password: String) throws -> String {
        try QMacsCoreBridge.decrypt(envelope: envelope, password: password)
    }

    func mfaConfiguration(password: String, method: VaultMFAMethod, secret: String, code: String, keyCode: String) throws -> VaultMFAConfiguration {
        switch method {
        case .none: return .none
        case .totp:
            guard TOTP.validate(code: code.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret) else {
                throw VaultMFAAccessError.invalidCode
            }
            return .totp(secretEnvelope: try QMacsCoreBridge.encryptMFASecret(secret, password: password))
        case .securityKey:
            let normalizedCode = keyCode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalizedCode.count >= 16 else { throw VaultMFAAccessError.codeRequired("A static key code with at least 16 characters") }
            return .securityKey(verifier: try QMacsCoreBridge.createPasswordVerifier(password: normalizedCode))
        }
    }

    func createMetadata(password: String, method: VaultMFAMethod, secret: String, code: String, keyCode: String,
                        imageSizeMiB: Int = VaultMetadata.defaultImageSizeMiB) throws -> VaultMetadata {
        guard VaultMetadata.imageSizesMiB.contains(imageSizeMiB) else { throw VaultFormatError.unsupportedFormat }
        let verifier = try QMacsCoreBridge.createPasswordVerifier(password: password)
        let mfa = try mfaConfiguration(password: password, method: method, secret: secret, code: code, keyCode: keyCode)
        var metadata = VaultMetadata.create(passwordVerifier: verifier, mfa: mfa)
        metadata.imageSizeMiB = imageSizeMiB
        return metadata
    }

    func rotate(buffers: [EditorBuffer], metadata: VaultMetadata?, oldPassword: String, newPassword: String, directory: URL, expectedRevision: VaultRevision, validateLocation: (@Sendable () throws -> Void)? = nil) throws -> (buffers: [EditorBuffer], metadata: VaultMetadata, revision: VaultRevision) {
        guard let metadata else { throw CocoaError(.fileReadCorruptFile) }
        try QMacsCoreBridge.verifyPassword(verifier: metadata.passwordVerifier, password: oldPassword)
        var rewrapped = buffers
        for index in rewrapped.indices {
            if let envelope = rewrapped[index].encryptedSnapshot {
                let text = try QMacsCoreBridge.decrypt(envelope: envelope, password: oldPassword)
                rewrapped[index].encryptedSnapshot = try QMacsCoreBridge.encrypt(plaintext: text, password: newPassword)
            }
        }
        var mfa = metadata.mfa
        if mfa.method == .totp {
            guard let envelope = mfa.totpSecretEnvelope else { throw VaultMFAAccessError.missingSecret }
            let secret = try QMacsCoreBridge.decryptMFASecret(envelope: envelope, password: oldPassword)
            mfa.totpSecretEnvelope = try QMacsCoreBridge.encryptMFASecret(secret, password: newPassword)
            mfa.updatedAt = .now
        }
        let next = metadata.rotating(to: try QMacsCoreBridge.createPasswordVerifier(password: newPassword), mfa: mfa)
        let saved = try service.save(buffers: rewrapped, password: newPassword, directory: directory, metadata: next, expectedRevision: expectedRevision, validateLocation: validateLocation)
        return (rewrapped, saved.metadata, saved.revision)
    }
}
