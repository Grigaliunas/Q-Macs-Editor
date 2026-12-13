import Foundation
import Darwin
import CryptoKit

struct VaultRevision: Codable, Equatable, Sendable {
    private let digest: Data

    fileprivate init(contents: Data) {
        digest = Data(SHA256.hash(data: contents))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        digest = try container.decode(Data.self)
        guard digest.count == SHA256.byteCount else { throw CocoaError(.fileReadCorruptFile) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(digest)
    }
}

enum VaultRevisionError: LocalizedError {
    case changedOnDisk

    var errorDescription: String? {
        "The vault changed on disk. Save an encrypted recovery copy to preserve your edits."
    }
}

enum VaultFormatError: LocalizedError {
    case migrationRequired
    case metadataMismatch
    case unsupportedFormat
    case oversizedFile
    case imageFull
    case imageSizeChanged

    var errorDescription: String? {
        switch self {
        case .migrationRequired:
            "This legacy vault requires the explicit Import Legacy Vault action."
        case .metadataMismatch:
            "Vault metadata does not match its authenticated payload."
        case .unsupportedFormat:
            "Unsupported or corrupt vault format."
        case .oversizedFile:
            "Vault exceeds the supported file size."
        case .imageFull:
            "The vault image is full. Reduce the document contents and retry. The saved vault is unchanged."
        case .imageSizeChanged:
            "An existing vault image must keep its original size and format."
        }
    }
}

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
    static let bytesPerMiB = 1024 * 1024
    static let maximumVaultFileBytes = 32 * bytesPerMiB
    private static let imageMagic = Data("QMACSIV3".utf8)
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

    #if os(macOS)
    static var defaultDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".qmacs", isDirectory: true)
    }
    #endif

    func vaultURL(in directory: URL) -> URL {
        directory.appendingPathComponent("vault.qmacs", isDirectory: false)
    }

    func backupURL(in directory: URL) -> URL {
        directory.appendingPathComponent("vault.qmacs.backup", isDirectory: false)
    }

    @discardableResult
    func save(
        buffers: [EditorBuffer],
        password: String,
        directory: URL,
        metadata existingMetadata: VaultMetadata? = nil,
        expectedRevision: VaultRevision? = nil,
        validateLocation: (@Sendable () throws -> Void)? = nil
    ) throws -> (metadata: VaultMetadata, revision: VaultRevision) {
        let (vaultData, metadata) = try encodeVault(buffers: buffers, password: password, metadata: existingMetadata,
                                                   importingRawArchive: expectedRevision != nil && existingMetadata == nil)
        try validateLocation?()
        if expectedRevision == nil { try preparePrivateDirectory(directory) }
        let vault = vaultURL(in: directory)
        let backup = backupURL(in: directory)
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        func store(at target: URL, backupAt backupTarget: URL) {
            result = Result {
                try withDirectoryWriteLock(target.deletingLastPathComponent()) {
                    try validateLocation?()
                    let exists = try CloudVaultDocuments.cachedVaultExists(at: target)
                    guard exists == (expectedRevision != nil) else { throw VaultRevisionError.changedOnDisk }
                    try PrivateFileStorage.withStagedFile(vaultData, in: target.deletingLastPathComponent()) { stagedVault in
                        guard let expectedRevision else {
                            try validateLocation?()
                            try publish(stagedVault, to: target, createOnly: true)
                            return
                        }
                        let previous = try readVaultData(at: target, matching: expectedRevision)
                        if previous.starts(with: Self.imageMagic),
                           metadata.imageSizeMiB == nil || vaultData.count != previous.count {
                            throw VaultFormatError.imageSizeChanged
                        }
                        try PrivateFileStorage.withStagedFile(previous, in: backupTarget.deletingLastPathComponent()) { stagedBackup in
                            _ = try readVaultData(at: target, matching: expectedRevision)
                            try validateLocation?()
                            try publish(stagedBackup, to: backupTarget)
                            try publish(stagedVault, to: target)
                        }
                    }
                }
            }
        }
        if expectedRevision == nil {
            coordinator.coordinate(writingItemAt: vault, options: .forReplacing, error: &coordinationError) { url in
                store(at: url, backupAt: backup)
            }
        } else {
            coordinator.coordinate(writingItemAt: vault, options: .forReplacing, writingItemAt: backup,
                                   options: .forReplacing, error: &coordinationError) { vault, backup in
                store(at: vault, backupAt: backup)
            }
        }
        if let coordinationError {
            if let error = coordinationError as? CocoaError, expectedRevision != nil,
               error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile { throw VaultRevisionError.changedOnDisk }
            throw coordinationError
        }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
        return (metadata, VaultRevision(contents: vaultData))
    }

    func encodeVault(
        buffers: [EditorBuffer],
        password: String,
        metadata existingMetadata: VaultMetadata?,
        importingRawArchive: Bool = false
    ) throws -> (data: Data, metadata: VaultMetadata) {
        try QMacsCoreBridge.validatePassword(password)
        var metadata: VaultMetadata
        if let existingMetadata {
            try existingMetadata.validate()
            // Reject mismatched credentials before changing any file. Rotation
            // supplies a coherent new verifier together with the new password.
            try QMacsCoreBridge.verifyPassword(verifier: existingMetadata.passwordVerifier, password: password)
            metadata = existingMetadata.upgraded()
        } else {
            metadata = VaultMetadata.create(
                passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: password)
            )
            if !importingRawArchive { metadata.imageSizeMiB = VaultMetadata.defaultImageSizeMiB }
        }
        metadata.updatedAt = .now
        try metadata.validate()
        let payload = VaultPayload(buffers: try vaultDocuments(buffers), metadata: metadata)
        if let size = metadata.imageSizeMiB {
            let compact = JSONEncoder()
            compact.dateEncodingStrategy = .iso8601
            compact.outputFormatting = [.withoutEscapingSlashes]
            var data = try compact.encode(payload)
            defer { data.resetBytes(in: data.indices) }
            let image = try QMacsCoreBridge.sealImage(data, password: password, byteCount: size * Self.bytesPerMiB)
            return (image, metadata)
        }
        let data = try encoder.encode(payload)
        guard let plaintext = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let payloadEnvelope = try QMacsCoreBridge.encrypt(plaintext: plaintext, password: password)
        let vaultFile = VaultFile.create(metadata: metadata, payloadEnvelope: payloadEnvelope)
        let vaultData = try encoder.encode(vaultFile)
        guard vaultData.count <= Self.maximumVaultFileBytes else {
            throw VaultFormatError.oversizedFile
        }
        return (vaultData, metadata)
    }

    /// Locks the directory inode, which stays stable across atomic vault replacements.
    private func withDirectoryWriteLock(_ directory: URL, perform: () throws -> Void) throws {
        var descriptor: Int32
        repeat {
            descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK)
        } while descriptor < 0 && errno == EINTR
        guard descriptor >= 0 else {
            if errno == ENOENT { throw VaultRevisionError.changedOnDisk }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { Darwin.close(descriptor) }
        try perform()
    }

    func saveRecoveryCopy(buffers: [EditorBuffer], password: String, metadata: VaultMetadata, in parent: URL) throws -> URL {
        let directory = parent.appendingPathComponent("Qmacs-Recovery-\(UUID().uuidString)", isDirectory: true)
        guard Darwin.mkdir(directory.path, mode_t(0o700)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        do {
            // Only a new, separately named recovery copy may use a larger size.
            var copy = metadata
            while true {
                do {
                    try save(buffers: buffers, password: password, directory: directory, metadata: copy)
                    return vaultURL(in: directory)
                } catch VaultFormatError.imageFull {
                    guard let current = copy.imageSizeMiB,
                          let larger = VaultMetadata.imageSizesMiB.first(where: { $0 > current })
                    else { throw VaultFormatError.imageFull }
                    copy.imageSizeMiB = larger
                }
            }
        } catch {
            // Only remove an empty directory created by this operation.
            Darwin.rmdir(directory.path)
            throw error
        }
    }

    func load(
        password: String,
        mfaCode: String,
        directory: URL,
        allowLegacyMigration: Bool = false,
        validateLocation: (@Sendable () throws -> Void)? = nil
    ) throws -> (buffers: [EditorBuffer], metadata: VaultMetadata?, revision: VaultRevision) {
        let vaultData = try coordinatedRead(at: vaultURL(in: directory), validateLocation: validateLocation)
        let (buffers, metadata) = try decodeVault(vaultData, password: password, mfaCode: mfaCode, allowLegacyMigration: allowLegacyMigration)
        try validateLocation?()
        return (buffers, metadata, VaultRevision(contents: vaultData))
    }

    func decodeVault(
        _ vaultData: Data,
        password: String,
        mfaCode: String,
        allowLegacyMigration: Bool = false
    ) throws -> (buffers: [EditorBuffer], metadata: VaultMetadata?) {
        guard vaultData.count <= Self.maximumVaultFileBytes else { throw VaultFormatError.oversizedFile }
        if vaultData.starts(with: Self.imageMagic) {
            let size = vaultData.count / Self.bytesPerMiB
            guard VaultMetadata.imageSizesMiB.contains(size), vaultData.count == size * Self.bytesPerMiB else {
                throw VaultFormatError.unsupportedFormat
            }
            var data = try QMacsCoreBridge.openImage(vaultData, password: password)
            defer { data.resetBytes(in: data.indices) }
            let payload = try decoder.decode(VaultPayload.self, from: data)
            guard payload.metadata.imageSizeMiB == size else { throw VaultFormatError.metadataMismatch }
            try authenticate(password: password, code: mfaCode, metadata: payload.metadata)
            return (try vaultDocuments(payload.buffers), payload.metadata)
        }
        let payloadEnvelope: String
        let metadata: VaultMetadata?

        guard let object = try JSONSerialization.jsonObject(with: vaultData) as? [String: Any] else {
            throw VaultFormatError.unsupportedFormat
        }
        let buffers: [EditorBuffer]
        if object["metadata"] != nil || object["payloadEnvelope"] != nil {
            // Decode errors in a structured vault must never fall through to a
            // weaker historical format.
            let vaultFile = try decoder.decode(VaultFile.self, from: vaultData)
            try vaultFile.validate()
            if vaultFile.metadata.requiresExplicitMigration && !allowLegacyMigration {
                throw VaultFormatError.migrationRequired
            }
            try QMacsCoreBridge.verifyPassword(
                verifier: vaultFile.metadata.passwordVerifier,
                password: password
            )
            payloadEnvelope = vaultFile.payloadEnvelope
            metadata = vaultFile.metadata
            let plaintext = try QMacsCoreBridge.decrypt(envelope: payloadEnvelope, password: password)
            guard let data = plaintext.data(using: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if vaultFile.version == VaultFile.currentVersion {
                let payload = try decoder.decode(VaultPayload.self, from: data)
                guard payload.metadata == vaultFile.metadata else {
                    throw VaultFormatError.metadataMismatch
                }
                buffers = payload.buffers
            } else {
                buffers = try decoder.decode([EditorBuffer].self, from: data)
            }
            // This is a supplemental local unlock gate. The master password
            // decrypts the vault; the gate is not an independent encryption key.
            try verifyMFA(vaultFile.metadata.mfa, password: password, code: mfaCode)
        } else {
            guard Set(object.keys) == Set(["version", "algorithms", "salt", "nonce", "ciphertext"]) else {
                throw VaultFormatError.unsupportedFormat
            }
            guard allowLegacyMigration else {
                throw VaultFormatError.migrationRequired
            }
            guard let legacyEnvelope = String(data: vaultData, encoding: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            payloadEnvelope = legacyEnvelope
            metadata = nil
            let plaintext = try QMacsCoreBridge.decrypt(envelope: payloadEnvelope, password: password)
            guard let data = plaintext.data(using: .utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // A v2 payload object cannot be downgraded to the legacy array.
            buffers = try decoder.decode([EditorBuffer].self, from: data)
        }
        return (try vaultDocuments(buffers), metadata)
    }

    private func vaultDocuments(_ buffers: [EditorBuffer]) throws -> [EditorBuffer] {
        guard buffers.allSatisfy({ !$0.id.isEmpty }), Set(buffers.map(\.id)).count == buffers.count else {
            throw VaultFormatError.unsupportedFormat
        }
        return buffers.map { buffer in
            var vaultBuffer = buffer
            vaultBuffer.location = .vault
            vaultBuffer.sourcePath = nil
            return vaultBuffer
        }
    }

    func readMetadata(directory: URL, coordinated: Bool = false) -> VaultMetadata? {
        let vaultURL = vaultURL(in: directory)
        // v3 has no public metadata. Avoid loading large images on every
        // redraw of the locked form. This prefix is never used for unlock.
        guard let prefix = try? PrivateFileStorage.read(at: vaultURL, maxBytes: Self.maximumVaultFileBytes,
                                                       prefixLimit: Self.imageMagic.count),
              prefix != Self.imageMagic else { return nil }
        guard
            let vaultData = try? (coordinated ? coordinatedRead(at: vaultURL) : readVaultData(at: vaultURL)),
            let vaultFile = try? decoder.decode(VaultFile.self, from: vaultData),
            (try? vaultFile.validate()) != nil
        else {
            return nil
        }
        return vaultFile.metadata
    }

    func exists(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: vaultURL(in: directory).path)
    }

    func coordinatedRead(at url: URL, validateLocation: (@Sendable () throws -> Void)? = nil) throws -> Data {
        try validateLocation?()
        _ = try CloudVaultDocuments.cachedVaultExists(at: url)
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { source in
            result = Result {
                try validateLocation?()
                _ = try CloudVaultDocuments.cachedVaultExists(at: source)
                return try readVaultData(at: source)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private func readVaultData(at url: URL, matching revision: VaultRevision) throws -> Data {
        let data: Data
        do {
            data = try readVaultData(at: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw VaultRevisionError.changedOnDisk
        } catch let error as POSIXError where error.code == .ENOENT {
            throw VaultRevisionError.changedOnDisk
        } catch is VaultFormatError {
            throw VaultRevisionError.changedOnDisk
        }
        guard VaultRevision(contents: data) == revision else { throw VaultRevisionError.changedOnDisk }
        return data
    }

    private func readVaultData(at url: URL) throws -> Data {
        do {
            return try PrivateFileStorage.read(at: url, maxBytes: Self.maximumVaultFileBytes)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw VaultFormatError.oversizedFile
        } catch let error as CocoaError where error.code == .fileReadCorruptFile {
            throw VaultFormatError.unsupportedFormat
        } catch let error as POSIXError where error.code == .ELOOP {
            throw VaultFormatError.unsupportedFormat
        }
    }

    private func preparePrivateDirectory(_ directory: URL) throws {
        // Creation attributes apply only to new directories. Existing folders may be shared.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    private func publish(_ temporaryURL: URL, to url: URL, createOnly: Bool = false) throws {
        let status = createOnly
            ? Darwin.renamex_np(temporaryURL.path, url.path, UInt32(RENAME_EXCL))
            : Darwin.rename(temporaryURL.path, url.path)
        guard status == 0 else {
            if createOnly && errno == EEXIST { throw VaultRevisionError.changedOnDisk }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    func authenticate(password: String, code: String, metadata: VaultMetadata) throws {
        try metadata.validate()
        try QMacsCoreBridge.verifyPassword(verifier: metadata.passwordVerifier, password: password)
        try verifyMFA(metadata.mfa, password: password, code: code)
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
