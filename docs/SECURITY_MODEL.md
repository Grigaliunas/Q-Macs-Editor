# Security Model

## Implemented

- The Rust core derives per-operation symmetric keys with Argon2id using a random salt.
- Buffer and vault payloads are encrypted with XChaCha20-Poly1305 and authenticated additional data.
- Derived keys are zeroized in Rust after encrypt/decrypt operations.
- The master password is not stored in plaintext or reversible app settings.
- `vault.qmacs` stores an Argon2id + XChaCha20-Poly1305 encrypted verifier for password validation.
- Master password changes rotate the verifier and re-encrypt the full vault payload under the new password.
- Password strength is enforced before vault creation and master password rotation.
- MFA supports RFC 6238-style TOTP and security-key code verification.
- TOTP secrets are encrypted with a separate MFA AAD before storage in `vault.qmacs`.
- Security-key code mode stores only an encrypted verifier and can be used with a YubiKey static password slot.
- The app runs fully offline and does not include network sync code.

## Modeled But Not Complete

- Hybrid X25519 + ML-KEM device key exchange.
- ML-DSA verification for updates, scripts, and synced payloads.
- SQLCipher database storage.
- Full in-memory wiping of Swift `String` buffer contents on lock.
- Hardware-backed secret wrapping. The current design avoids Keychain plaintext password storage and keeps the vault portable.
- Full FIDO2/WebAuthn ceremony with hardware attestation.

## Distribution Note

The project is intended for QGPL v3.0 distribution. Add the canonical license text before public binary distribution.
