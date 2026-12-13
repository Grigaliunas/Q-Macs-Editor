# Security Model

## Implemented

### Fixed-size images in 0.4.0

New vaults use a [version 3 binary image](TECHNICAL_SPECIFICATION.md#vault-image-v3). Every write generates a new ML-KEM-1024 key pair from a random seed and encapsulates a fresh secret. Argon2id and HKDF protect the private seed under the master password. The content key depends on both the KEM secret and the password-derived root. XChaCha20-Poly1305 authenticates the header, payload and padding. File size, format, storage path and provider history can remain observable. Document names, data, used space, verifier and supplemental policy are inside the encrypted body.

The portable file contains all material required to open it with the password. A stolen file permits offline password guessing. A successful guess recovers the private seed. ML-KEM supplies no additional independent factor or forward secrecy in this design. A prior valid image can be replayed outside an active session. Use a high-entropy master passphrase and keep trusted backups.

The container format is specific to Qmacs. It has not been independently reviewed or certified. The [RustCrypto ML-KEM library](https://docs.rs/ml-kem/0.3.7/ml_kem/#%EF%B8%8F-security-warning) also reports no independent audit. The manifest keeps `production_ready` false. The [NIST ML-KEM standard](https://csrc.nist.gov/pubs/fips/203/final) describes the KEM primitive, without certifying the application or its key management.

### Vault and editor behavior

- The Rust core derives per-operation symmetric keys with Argon2id using a random salt.
- Buffer and vault payloads are encrypted with XChaCha20-Poly1305 and authenticated additional data.
- Derived keys are zeroized in Rust after encrypt/decrypt operations.
- The master password is not persisted in plaintext or reversible app settings. The unlocked Swift app holds a copy in memory for encrypted saves; Swift strings do not provide a reliable memory-wiping guarantee.
- `vault.qmacs` stores an Argon2id + XChaCha20-Poly1305 encrypted verifier for password validation.
- Master password changes rotate the verifier and re-encrypt the full vault payload under the new password.
- The app uses a separate unlocked-session credential for ordinary saves. Editing a password entry field does not change that credential.
- Version 2 encrypts the documents and a copy of the security metadata together, and rejects inconsistent public metadata. Unsupported versions and implicit legacy downgrade paths are rejected; legacy migration is an explicit action.
- Password rotation also re-encrypts stored document snapshots and MFA material. The previous encrypted vault is retained as `vault.qmacs.backup` before replacement; after rotation that backup still requires the previous password.
- Newly created vault directories use mode `0700`. Existing selected directories keep their permissions. Vault files and backups use `0600`.
- Each session records the SHA-256 digest of the encrypted file it loaded. Saves, password changes, MFA updates and migrations check the expected revision. Qmacs writers coordinate replacement and backup under a directory lock. A detected conflict offers a separate encrypted recovery vault with the session's unlock policy.
- Closing a vault document hides its editor without deleting its saved entry. Lock clears the loaded vault documents, their saved baselines, preview text, and undo histories.
- Idle timeout, system sleep, screen sleep and session resignation request a lock. Clean vaults close without writing. Lock removes vault contents from the editor, search and Undo before saving dirty documents. On write failure, recovery requires the session's original password and supplemental check, even when the disk is unavailable.
- Mac vault checkpoints encrypt the documents, saved baselines, original source, revision and unlock policy using a random AES-256-GCM key. The Rust core wraps it with the image key derivation in a separate domain. Older password-wrapped journals remain readable. Recovery verifies the authenticated policy and original credentials and offers a separate encrypted vault. Temporary vault checkpoint files also contain only ciphertext. If sealing fails, screen-lock recovery keeps a private in-memory fallback. An unexpected exit can lose edits newer than the last successful checkpoint.
- Ordinary file drafts are plaintext in the app’s private Application Support directory. Session folders request mode `0700` and checkpoint files request `0600`. A process holds an exclusive lease on its session. Recovery opens ordinary documents as detached copies, keeping original files untouched.
- Password strength is enforced before vault creation and master password rotation.
- Normal app unlock can require a supplemental RFC 6238-style TOTP or static-code check.
- TOTP secrets are encrypted with a separate MFA AAD before storage in `vault.qmacs`.
- Static-code mode stores an encrypted verifier and can accept a hardware token's static password slot. It is not FIDO2/WebAuthn authentication.
- The Mac encrypts vault contents locally. In the default location, iCloud Drive synchronizes the encrypted vault and any encrypted backup across devices on the same Apple Account. A manual local folder supports offline use.

## Supplemental Check Boundary

TOTP and static-code checks are enforced by the local application during ordinary unlock. Vault encryption is derived from the master password alone. Someone who obtains both the vault file and the master password can decrypt the payload outside this application; the stored TOTP secret is also protected by that password. These checks must not be described as an independent cryptographic factor protecting stolen vault files. A future independent second factor would need separate key material or hardware-backed wrapping and a defined recovery model.

Ordinary Files buffers are plaintext files chosen by the user and are separate from encrypted Vault buffers. Local encryption protects vault data at rest, not against a compromised operating system or inspection of an unlocked process.

Configuration is stored in the actual account home at `~/.qmacs/config.json`, with directory/file modes `0700`/`0600`. It contains preferences and directory bookmarks. The sandboxed app retains the configuration access bookmark and vault selection in app defaults so it can reopen the chosen location. Ordinary file revision checks and canonical path checks reduce accidental overwrites but do not provide an atomic compare-and-swap against another process writing at the same time, or identify hard links as the same document.

## Reserved or Not Implemented

- Hybrid X25519 + ML-KEM device key exchange.
- ML-DSA verification for updates, scripts, and synced payloads.
- SQLCipher database storage.
- Full in-memory wiping of Swift `String` buffer contents on lock.
- Hardware-backed secret wrapping. The current design avoids Keychain plaintext password storage and keeps the vault portable.
- Full FIDO2/WebAuthn ceremony with hardware attestation.

Classic v2 archives retain their existing Argon2id and XChaCha20-Poly1305 protection until explicitly converted. The backup created at conversion still uses that format. Provider history and previous backups may retain older encrypted versions that still open with the previous password.

## Distribution Note

The project is intended for QGPL v3.0 distribution. Add the canonical license text before public binary distribution.

Local packaging omits the export-compliance plist declaration unless it is explicitly supplied. App Store candidate packaging requires `ITS_APP_USES_NON_EXEMPT_ENCRYPTION=true|false` from the completed export-compliance assessment; the scripts do not determine exemption status. Candidate packaging does not regenerate screenshots. The image validator checks file format, dimensions, and plist structure, not whether screenshots accurately depict the release build.
