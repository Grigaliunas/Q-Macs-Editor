import Darwin
import Foundation

struct RecoveredVaultDraft: Codable {
    let vaultDirectory: URL
    let revision: VaultRevision
    let metadata: VaultMetadata
    let draft: VaultLockDraft

    fileprivate func validate() throws {
        try metadata.validate()
        guard vaultDirectory.isFileURL, vaultDirectory.path.hasPrefix("/"),
              metadata.version == VaultMetadata.currentVersion else { throw CocoaError(.fileReadCorruptFile) }
        for documents in [draft.documents, draft.savedDocuments] {
            guard documents.allSatisfy({ $0.location == .vault && !$0.id.isEmpty }),
                  Set(documents.map(\.id)).count == documents.count else { throw CocoaError(.fileReadCorruptFile) }
        }
    }
}

private struct VaultDraftFile: Codable {
    static let maximumPayloadBytes = 64 * 1024 * 1024
    static let maximumFileBytes = maximumPayloadBytes + 64 * 1024
    let version: Int
    let sealed: SealedVaultDraft
}

extension VaultIO {
    static let recoveryDraftFilename = "vault-draft.qmacs"

    /// The caller owns a private, leased session directory for the lifetime of the checkpoint.
    func writeRecoveryDraft(_ draft: VaultLockDraft, password: String, metadata: VaultMetadata,
                            revision: VaultRevision, vaultDirectory: URL, to file: URL) throws {
        guard file.lastPathComponent == Self.recoveryDraftFilename else { throw CocoaError(.fileWriteInvalidFileName) }
        let record = RecoveredVaultDraft(vaultDirectory: vaultDirectory.standardizedFileURL, revision: revision,
                                         metadata: metadata, draft: draft)
        try record.validate()
        try QMacsCoreBridge.verifyPassword(verifier: metadata.passwordVerifier, password: password)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let plaintext = try encoder.encode(record)
        guard plaintext.count <= VaultDraftFile.maximumPayloadBytes else { throw VaultFormatError.oversizedFile }
        let sealed = try SealedVaultDraft(plaintext, password: password, purpose: .recoveryJournal)
        let data = try encoder.encode(VaultDraftFile(version: 1, sealed: sealed))
        guard data.count <= VaultDraftFile.maximumFileBytes else { throw VaultFormatError.oversizedFile }
        try PrivateFileStorage.replace(data, at: file)
    }

    /// Authenticate the checkpoint's own encrypted policy, even if the original vault is unavailable.
    func readRecoveryDraft(at file: URL, password: String, code: String) throws -> RecoveredVaultDraft {
        guard file.lastPathComponent == Self.recoveryDraftFilename else { throw CocoaError(.fileReadInvalidFileName) }
        let bytes = try PrivateFileStorage.read(at: file, maxBytes: VaultDraftFile.maximumFileBytes)
        let decoder = PropertyListDecoder()
        let outer = try decoder.decode(VaultDraftFile.self, from: bytes)
        guard outer.version == 1 else { throw VaultFormatError.unsupportedFormat }
        let plaintext = try outer.sealed.open(password: password, purpose: .recoveryJournal)
        guard plaintext.count <= VaultDraftFile.maximumPayloadBytes else { throw VaultFormatError.oversizedFile }
        let record = try decoder.decode(RecoveredVaultDraft.self, from: plaintext)
        try record.validate()
        try authenticate(password: password, code: code, metadata: record.metadata)
        return record
    }

    func removeRecoveryDraft(at file: URL) throws {
        guard file.lastPathComponent == Self.recoveryDraftFilename else { throw CocoaError(.fileWriteInvalidFileName) }
        guard Darwin.unlink(file.path) == 0 || errno == ENOENT else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }
}
