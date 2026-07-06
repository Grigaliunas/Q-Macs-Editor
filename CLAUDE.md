# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Q-Macs Editor is a native macOS SwiftUI editor (offline-first, encrypted workspace inspired by GNU Emacs) backed by a Rust cryptographic core. The repo also contains an unrelated Vite-built static landing site deployed to Vercel.

## Commands

### macOS app (primary)

```bash
./script/build_and_run.sh              # build Rust core + Swift app, stage dist/Q-Macs Editor.app, launch it
./script/build_and_run.sh --verify     # same, then assert the process is running (CI-style check)
./script/build_and_run.sh --debug      # launch under lldb
./script/build_and_run.sh --logs       # launch + stream process logs
```

The script is the source of truth for the build: it runs `cargo build --release` in `CoreRust/`, then `swift build -c release`, then assembles and ad-hoc signs the `.app` bundle in `dist/`. Building the Swift package alone (`swift build`) requires `CoreRust/target/release/libqmacs_core.dylib` to already exist — build the Rust core first.

### Rust core tests

```bash
cargo test --manifest-path CoreRust/Cargo.toml                # all tests
cargo test --manifest-path CoreRust/Cargo.toml <test_name>    # single test
```

Tests live in a `#[cfg(test)]` module at the bottom of `CoreRust/src/lib.rs`. There are no Swift tests.

### Landing site (Vite)

```bash
npm run dev        # dev server on 127.0.0.1
npm run build      # builds index/privacy/license pages into web-dist/
npm run preview
```

### App Store assets

```bash
./script/generate_app_store_assets.swift
./script/validate_app_store_assets.sh
./script/build_app_store_candidate.sh   # requires APP_SIGN_IDENTITY / INSTALLER_SIGN_IDENTITY env vars
```

## Architecture

Three layers, bridged over a C ABI:

1. **Rust core** — `CoreRust/src/lib.rs` (single file, `cdylib` producing `libqmacs_core.dylib`). Owns all cryptography: Argon2id key derivation, XChaCha20-Poly1305 encryption of buffers/vault/MFA secrets, password verifiers, plus the embedded Lisp evaluator and the `.rqmod` validator. Exported functions are `qmacs_core_*` returning JSON strings that must be freed with `qmacs_core_free_string`.

2. **C bridge** — `Sources/CQMacsCore/` is a header-only SwiftPM target (`include/qmacs_core.h` declares the Rust exports; `qmacs_core.c` is empty). `Package.swift` links against `CoreRust/target/release` via unsafe linker flags and sets an rpath to `@executable_path/../Frameworks` for the bundled dylib.

3. **Swift app** — `Sources/QMacsEditor/`:
   - `Services/QMacsCoreBridge.swift` is the only place that calls the C ABI. It decodes the JSON envelopes (`{"ok": ..., "error": ...}` style) returned by Rust; all other Swift code goes through it, never through `CQMacsCore` directly.
   - `Stores/WorkspaceStore.swift` (`@Observable`) is the app's central state: buffer list, vault lifecycle (create/unlock/save/lock), MFA, themes, syntax profiles. Most feature logic converges here.
   - `Services/FileVaultService.swift` handles the encrypted `vault.qmacs` on disk (default location `~/.qmacs`).
   - `Views/` are SwiftUI views around a `NavigationSplitView` (sidebar / detail / inspector); `Models/` are value types mirroring the Rust JSON payloads (snake_case → camelCase via `JSONDecoder.convertFromSnakeCase`).

When adding a Rust core function: export it in `lib.rs`, declare it in `Sources/CQMacsCore/include/qmacs_core.h`, wrap it in `QMacsCoreBridge.swift`, and free the returned string via the existing `takeString` helper pattern.

## Security constraints

Documented in `docs/SECURITY_MODEL.md` and `docs/TECHNICAL_SPECIFICATION.md` — keep changes consistent with these:

- The master password is never stored; `vault.qmacs` holds only an encrypted verifier. Derived keys are zeroized in Rust after use.
- The app is fully offline — do not add network/sync code.
- PQC surfaces (ML-KEM, ML-DSA, SQLCipher storage) are modeled in docs/manifest but intentionally not implemented; the active crypto path is Argon2id + XChaCha20-Poly1305 only. Don't present the reserved surfaces as implemented.

## Licensing

Distributed under the Quantum General Public License (QGPL) v3.0 (see `LICENSE.md`, canonical text at https://qgpl.org/).
