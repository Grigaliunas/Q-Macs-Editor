# Q-Macs Editor

Q-Macs Editor is a native macOS SwiftUI editor shell backed by a Rust cryptographic core. It is built as an offline-first, encrypted, extensible workspace inspired by GNU Emacs.

## Current Build

- Native SwiftUI macOS app using `NavigationSplitView`, inspector panels, commands, settings, and app-bundle launch.
- Rust `cdylib` core bridged through C headers into Swift.
- Argon2id key derivation and XChaCha20-Poly1305 buffer/vault encryption.
- Separate editable Files and password-gated Vault sections in the sidebar.
- Encrypted vault creation, unlock, save, lock, and folder selection with `~/.qmacs` as the default location.
- Master password change re-encrypts `vault.qmacs`; the password itself is never stored.
- Vault metadata stores only an Argon2id + XChaCha20-Poly1305 encrypted verifier.
- Password strength checks are enforced before vault creation and password rotation.
- MFA supports TOTP setup and security-key code verification for hardware tokens such as a YubiKey static slot.
- Embedded Rust Lisp evaluator for simple buffer queries.
- RQmod `.rqmod` syntax buffer template and validator for audit/risk models.
- Editor syntax switching for Auto, Plain Text, Markdown, Lisp, and RQmod profiles.
- Light, Dark, Q-Macs, and locally imported custom JSON editor themes.
- Project-local app bundle staging in `dist/Q-Macs Editor.app`.
- Codex Run action wired to `./script/build_and_run.sh`.

## Build And Run

```bash
./script/build_and_run.sh
```

Verification mode:

```bash
./script/build_and_run.sh --verify
```

## App Store Assets

Generate and validate App Store Connect assets:

```bash
./script/generate_app_store_assets.swift
./script/validate_app_store_assets.sh
```

The generated App Store submission notes live in `docs/app-store/APP_STORE_CONNECT.md`.

## Security Status

This repository has the PQC architecture surfaces modeled, but the ML-KEM, ML-DSA, SQLCipher, and sync implementations are not production-complete yet. The currently active cryptographic path is local Argon2id + XChaCha20-Poly1305 encryption in the Rust core.

## License

Q-Macs Editor is distributed under the Quantum General Public License (QGPL) v3.0. The canonical license text is published at https://qgpl.org/.
