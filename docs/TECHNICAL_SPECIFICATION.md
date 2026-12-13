# Qmacs Editor Technical Specification

## Summary

Qmacs Editor is an offline macOS text editor with separate ordinary files and an encrypted vault. It combines a native SwiftUI interface, a Rust cryptographic core, and an embedded Lisp layer for buffer queries.

## Document and configuration behavior

- Every launch starts with an empty `Untitled.md` ordinary document; vault unlock is optional.
- New/open documents appear in the left Files list, without an artificial document-count limit. Vault documents appear in their own section.
- New ordinary documents use Markdown by default. Settings selects the default Save As folder, with a persisted security-scoped bookmark for sandbox access.
- Configuration lives at the real user's `~/.qmacs/config.json` and contains preferences and folder bookmarks. The sandboxed app can request access through Settings → Allow ~/.qmacs Access. UserDefaults retains the access bookmark and a copy of the selected vault location so a folder choice survives relaunch when the JSON file is unavailable.
- A new Mac workspace uses the `Documents/vault.qmacs` file in the same `iCloud.org.qgpl.qmacs.editor` container as iOS. An existing local vault or manual folder selection is preserved on upgrade. The user can switch between iCloud Drive and a chosen folder.
- File sessions preserve UTF-8 or BOM-marked UTF-16/32 encoding. Canonical paths deduplicate aliases/symlinks; disk signatures reject conflicting writes. Hard-link identity and fully atomic coordination with external writers remain future work.
- Saved local files take their title, type and tags from their filename. Rename / Move updates the file on disk. Untitled files accept a suggested name for their first save. Vault entries persist editable titles, types and tags.
- Close uses Save/Discard/Cancel for dirty documents. Closing a vault document hides it without deleting it. A clean vault locks or quits without a write. Quit waits for unresolved edits.
- Serial `VaultIO` moves crypto and vault IO away from the main actor. Lock hides dirty vault documents before saving. On failure the running session retains an authenticated recovery draft. Separate on-disk checkpoints support recovery after process termination. An external revision conflict allows saving a new, independently openable encrypted copy under a user-selected folder.

Dirty documents are checkpointed in the background starting 750 ms after editing. A recovery sheet offers abandoned sessions only. Ordinary drafts reopen as detached copies. Vault checkpoints authenticate the original credentials and restore into a copy-only session. The last successful checkpoint survives a failed write. A complete ordinary checkpoint is limited to 256 MiB encoded, and the encrypted vault checkpoint supports a 64 MiB plaintext payload including saved baselines.

## Architecture

- Frontend: Native SwiftUI for the macOS editor, sidebar, inspector, commands, and settings.
- Core: Rust for cryptography, serialization, encrypted vault operations, and Lisp execution.
- Bridge: C ABI exported by Rust and imported into Swift through the `CQMacsCore` target.
- Storage: Offline-first encrypted file vault in the current build, with SQLCipher reserved for the production storage adapter.

## Cryptography

- Active local encryption: XChaCha20-Poly1305.
- Active KDF: Argon2id.
- New images use ML-KEM-1024 and HKDF-SHA-256 in the Rust core on macOS and iOS.
- Reserved sync KEM: Hybrid X25519 + ML-KEM.
- Reserved signature gate: ML-DSA.
- Vault contents and snapshots are encrypted at rest; ordinary files are plaintext.
- Vault v2 authenticates metadata inside the encrypted payload. Legacy migration is explicit when gate policy is absent; previous ciphertext is retained in `vault.qmacs.backup` before replacement. A backup from before rotation still needs its previous password.
- TOTP/static-code checks are supplemental local unlock checks; they are not independent cryptographic factors against an attacker with the vault file and master password.

### Vault image v3

The application opens a fixed-size binary file inside the editor. The filename remains `vault.qmacs`. The user chooses 1, 2, 4, 8, 16 or 32 MiB at creation or explicit conversion. The format is independent of the host filesystem. All offsets are zero-based. The supported file length is checked before performing expensive cryptography.

| Byte offset | Byte count | Field |
| ---: | ---: | --- |
| 0 | 8 | ASCII `QMACSIV3`, identifying this exact algorithm suite |
| 8 | 4 | Unsigned little-endian file length N |
| 12 | 16 | Argon2id salt |
| 28 | 24 | Seed encryption nonce |
| 52 | 24 | Content encryption nonce |
| 76 | 1,568 | ML-KEM-1024 encapsulation ciphertext |
| 1,644 | 64 | Encrypted private seed |
| 1,708 | 16 | Seed authentication tag |
| 1,724 | N − 1,740 | Encrypted payload length, payload and unused space |
| N − 16 | 16 | Content authentication tag |

Every write generates a fresh salt, nonces, private seed and encapsulation using OS randomness. [Argon2id](https://www.rfc-editor.org/rfc/rfc9106.html) v1.3 derives a 32-byte root from the UTF-8 master password and salt with 64 MiB, three passes and one lane. [ML-KEM-1024](https://csrc.nist.gov/pubs/fips/203/final) establishes a 32-byte shared secret. Both 32-byte encryption keys use [HKDF-SHA-256](https://www.rfc-editor.org/rfc/rfc5869.html).

1. The seed key uses the root as input, no explicit salt and ASCII info `qmacs-v3-seed`. XChaCha20-Poly1305 authenticates bytes 0 through 1,643 as associated data when wrapping the 64-byte seed.
2. The content key uses the KEM shared secret as input, the root as secret salt and ASCII info `qmacs-v3-content`. XChaCha20-Poly1305 authenticates the complete 1,724-byte header as associated data. The plaintext begins with a 4-byte little-endian length and compact UTF-8 JSON for `VaultPayload`. Zero padding fills the rest before encryption. The maximum JSON size is N − 1,744 bytes, including all document and security metadata.
3. Unlock authenticates the seed, reconstructs the decapsulation key, decapsulates and verifies the entire encrypted body. Only then does the app decode the payload, check the encrypted `imageSizeMiB` against the file, verify the password verifier and enforce any supplemental check. The inner metadata schema remains version 2. A legacy JSON archive declaring an image size is invalid.

The boundary uses the in-place `qmacs_core_vault_image` C ABI. An input length of zero requests decryption. Successful calls return the output length. The negative codes −2 and −1 indicate insufficient capacity and other failures respectively. Recovery keys use a distinct `QMACSDK3` domain, exactly 2,048 bytes of storage and a 32-byte plaintext AES key. Previously generated journals can still be read.

The Mac checks the previous encrypted revision and rejects an in-place image size change or downgrade before publishing the backup or new file. Full images cannot overwrite a saved version. A separate recovery copy can use the smallest larger supported capacity that fits. The iOS app can seal an over-capacity editing session in memory until the user unlocks and shortens the contents.

## Extensibility

Run Current Lisp Document (⌘↩) evaluates the active document’s top-level forms in order against one workspace snapshot. Evaluation runs off the main actor and stops at the first error. The editor displays earlier results and the failing form’s starting line. Editing the workspace, switching documents or locking the vault clears the result. The Settings query has its own source and result. The current Lisp evaluator supports:

- `(count-buffers)`
- `(list-titles)`
- `(find-tag "tag")`
- `(word-count)`
- `(+ 1 2)`, `(- 4 1)`, `(* 2 3)`, `(/ 8 2)`
- `(crypto-status)`

## RQmod Syntax Support

Qmacs Editor includes a dedicated `.rqmod` buffer type for post-quantum
cryptographic risk models. The Rust core validates the current MVP surface:

- `audit "name" { ... }`
- `targets = ["cidr", "host"]`
- `layers { transit { ... } use { ... } rest { ... } }`
- `score qars_ni { mosca { ... } }`
- `backend quantum { provider = spinqit; emit = qasm2; max_width = 3 }`
- `output { formats = [json, cbom, qasm] }`

Validation is a bounded lexical and structural check, not a full ResilQ compiler. It ignores strings/comments when examining declarations, checks delimiter order and nesting, and rejects trailing content. The inspector lists detected sections and declared outputs; it does not generate the output files.

## Production Gaps

- Obtain independent review of the image format and ML-KEM implementation. Integrate an audited ML-DSA provider before enabling signatures.
- Replace encrypted file vault with SQLCipher-backed storage where required.
- Add signed script packages and signed update verification.
- Add sync transport that uploads only opaque ciphertext blobs.
- Continue measuring initial highlight, typing and paste with real-world documents. The AppKit component benchmark excludes full window drawing.
- Complete broader signed-distribution, Intel and cross-system sandbox tests. Local smoke tests do not certify App Store approval.
