import CryptoKit
import Foundation

/// The documents and baselines needed to resume editing or discard changes after recovery.
struct VaultLockDraft: Codable {
    let documents: [EditorBuffer]
    let savedDocuments: [EditorBuffer]
    let closedIDs: Set<String>
    let selection: String?
}

enum LockedDraft {
    case sealed(SealedVaultDraft)
    // Keep edits behind the same authentication gate even if the crypto service itself fails.
    case pending(VaultLockDraft)
}

/// Wrap a random key so drafts containing both edits and baselines can exceed the vault payload limit.
struct SealedVaultDraft: Codable {
    enum Purpose: String {
        case lockedSession = "qmacs-locked-session-v1"
        case recoveryJournal = "qmacs-recovery-journal-v1"
    }

    private let keyEnvelope: String? // Recovery journals from earlier releases.
    private let pqcKey: Data?
    private let contents: Data

    init(_ data: Data, password: String, purpose: Purpose) throws {
        let key = SymmetricKey(size: .bits256)
        var bytes = key.withUnsafeBytes { Data($0) }
        defer { bytes.resetBytes(in: bytes.indices) }
        keyEnvelope = nil
        pqcKey = try QMacsCoreBridge.sealImage(bytes, password: password, byteCount: 2048)
        let box = try AES.GCM.seal(data, using: key, authenticating: Data(purpose.rawValue.utf8))
        guard let combined = box.combined else { throw CocoaError(.fileWriteUnknown) }
        contents = combined
    }

    func open(password: String, purpose: Purpose) throws -> Data {
        var key: Data
        if let pqcKey, pqcKey.count == 2048, keyEnvelope == nil {
            key = try QMacsCoreBridge.openImage(pqcKey, password: password)
        } else if let keyEnvelope, keyEnvelope.utf8.count <= 16 * 1024, pqcKey == nil {
            let encodedKey = try QMacsCoreBridge.decrypt(envelope: keyEnvelope, password: password)
            guard let legacy = Data(base64Encoded: encodedKey) else { throw CocoaError(.fileReadCorruptFile) }
            key = legacy
        } else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { key.resetBytes(in: key.indices) }
        guard key.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: contents), using: SymmetricKey(data: key),
                                authenticating: Data(purpose.rawValue.utf8))
    }
}

#if os(macOS)
extension VaultIO {
    func protectDraft(_ draft: VaultLockDraft, password: String) throws -> LockedDraft {
        try .sealed(SealedVaultDraft(JSONEncoder().encode(draft), password: password, purpose: .lockedSession))
    }

    func unlockDraft(_ draft: LockedDraft, password: String, code: String, metadata: VaultMetadata) throws -> VaultLockDraft {
        try authenticate(password: password, code: code, metadata: metadata)
        switch draft {
        case .pending(let documents):
            return documents
        case .sealed(let sealed):
            let bytes = try sealed.open(password: password, purpose: .lockedSession)
            return try JSONDecoder().decode(VaultLockDraft.self, from: bytes)
        }
    }
}
#endif
