# Q-Macs Editor Technical Specification

## Summary

Q-Macs Editor is a privacy-centric, end-to-end encrypted extensible computing environment for macOS. It combines a native SwiftUI interface, a Rust cryptographic and persistence core, and an embedded Lisp layer for programmable buffer workflows.

## Architecture

- Frontend: Native SwiftUI for the macOS editor, sidebar, inspector, commands, and settings.
- Core: Rust for cryptography, serialization, encrypted vault operations, and Lisp execution.
- Bridge: C ABI exported by Rust and imported into Swift through the `CQMacsCore` target.
- Storage: Offline-first encrypted file vault in the current build, with SQLCipher reserved for the production storage adapter.

## Cryptography

- Active local encryption: XChaCha20-Poly1305.
- Active KDF: Argon2id.
- Reserved sync KEM: Hybrid X25519 + ML-KEM.
- Reserved signature gate: ML-DSA.
- All user-controlled Lisp and buffer contents should be encrypted before durable storage.

## Extensibility

The current Lisp evaluator supports:

- `(count-buffers)`
- `(list-titles)`
- `(find-tag "tag")`
- `(word-count)`
- `(+ 1 2)`, `(- 4 1)`, `(* 2 3)`, `(/ 8 2)`
- `(crypto-status)`

## RQmod Syntax Support

Q-Macs Editor includes a dedicated `.rqmod` buffer type for post-quantum
cryptographic risk models. The Rust core validates the current MVP surface:

- `audit "name" { ... }`
- `targets = ["cidr", "host"]`
- `layers { transit { ... } use { ... } rest { ... } }`
- `score qars_ni { mosca { ... } }`
- `backend quantum { provider = spinqit; emit = qasm2; max_width = 3 }`
- `output { formats = [json, cbom, qasm] }`

Validation reports detected sections, output artefacts, and warnings in the
macOS inspector.

## Production Gaps

- Integrate audited ML-KEM and ML-DSA providers.
- Replace encrypted file vault with SQLCipher-backed storage where required.
- Add signed script packages and signed update verification.
- Add sync transport that uploads only opaque ciphertext blobs.
- Add memory-hard key lifecycle tests and UI-driven auto-lock.
