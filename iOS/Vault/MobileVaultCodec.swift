import Foundation

/// A session-only fallback when the image is full or the checkpoint cannot be written.
enum MobileLockDraft {
    case sealed(SealedVaultDraft)
    case pending(VaultPayload)
}

/// Runs the same archive codec and password checks as macOS off the interface actor.
actor MobileVaultCodec {
    private let service = FileVaultService()

    func create(password: String, imageSizeMiB: Int) throws -> VaultPayload {
        guard VaultMetadata.imageSizesMiB.contains(imageSizeMiB) else {
            throw QMacsCoreError.core("Select an available vault size.")
        }
        try QMacsCoreBridge.validatePassword(password)
        let strength = PasswordStrength.evaluate(password)
        guard strength.isStrong else {
            throw QMacsCoreError.core(strength.failures.joined(separator: " "))
        }
        let verifier = try QMacsCoreBridge.createPasswordVerifier(password: password)
        var metadata = VaultMetadata.create(passwordVerifier: verifier)
        metadata.imageSizeMiB = imageSizeMiB
        return VaultPayload(buffers: [], metadata: metadata)
    }

    func open(_ data: Data, password: String, code: String = "") throws -> VaultPayload {
        let (buffers, metadata) = try service.decodeVault(data, password: password, mfaCode: code)
        guard let metadata else { throw VaultFormatError.migrationRequired }
        return VaultPayload(buffers: buffers, metadata: metadata)
    }

    func seal(_ vault: VaultPayload, password: String) throws -> Data {
        try service.encodeVault(buffers: vault.buffers, password: password, metadata: vault.metadata).data
    }

    func protectDraft(_ vault: VaultPayload, password: String) -> MobileLockDraft {
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            return try .sealed(SealedVaultDraft(encoder.encode(vault), password: password, purpose: .lockedSession))
        } catch {
            // If sealing itself fails, don't discard the user's only copy or write plaintext.
            return .pending(vault)
        }
    }

    func unlockDraft(_ draft: MobileLockDraft, password: String, code: String) throws -> VaultPayload {
        let vault: VaultPayload
        switch draft {
        case .sealed(let sealed):
            let bytes = try sealed.open(password: password, purpose: .lockedSession)
            vault = try PropertyListDecoder().decode(VaultPayload.self, from: bytes)
        case .pending(let pending):
            vault = pending
        }
        // A conflicting provider snapshot can belong to a different password or MFA policy.
        try service.authenticate(password: password, code: code, metadata: vault.metadata)
        return vault
    }
}
