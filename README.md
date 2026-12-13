# Qmacs Editor

Qmacs Editor is a native macOS SwiftUI editor backed by a Rust cryptographic core. It keeps ordinary local files separate from an encrypted vault and supports small programmable buffer queries inspired by GNU Emacs.

See the [iPhone and iPad app guide](iOS/README.md) for mobile vault editing, sync locations and iOS build instructions.

## Current Build

- Native SwiftUI macOS app using `NavigationSplitView`, inspector panels, commands, settings, and app-bundle launch.
- Rust `cdylib` core bridged through C headers into Swift.
- New vaults use fixed-size encrypted images with Argon2id, ML-KEM-1024, HKDF-SHA-256 and XChaCha20-Poly1305. Existing v2 archives remain readable and editable.
- Separate editable Files and password-gated Vault sections in the sidebar.
- A blank `Untitled.md` buffer at startup; buffers are added as files are opened or created, without a fixed count limit. Files and Vault remain separate collections.
- On a fresh install, the Mac opens the encrypted vault in **iCloud Drive → Qmacs Editor → vault.qmacs**, shared with iPhone and iPad. An existing vault prompts for its master password.
- Master password change re-encrypts `vault.qmacs`; the password is not persisted in configuration. The unlocked app retains it in memory for encrypted saves.
- The vault uses an Argon2id + XChaCha20-Poly1305 encrypted password verifier.
- Password strength checks are enforced before vault creation and password rotation.
- Optional supplemental unlock checks use TOTP or a static code. These are local application checks, not an independent cryptographic factor for stolen vault files. Static-code mode can accept a hardware token's static password slot; FIDO2 authentication is not implemented.
- Embedded Rust Lisp evaluator for simple buffer queries.
- RQmod `.rqmod` syntax buffer template and validator for audit/risk models.
- Editor syntax switching for Auto, Plain Text, Markdown, Lisp, and RQmod profiles.
- Light, Dark, Qmacs, and locally imported custom JSON editor themes.
- Verified app bundles published to `dist/Qmacs Editor.app`.
- Codex Run action wired to `./script/build_and_run.sh`.

## Vault images in 0.4.0

1. Select **Vault** in the Mac sidebar. Choose an empty folder for a new vault. The local ad hoc build needs **Choose Folder**. An iCloud-enabled build can also use iCloud Drive.
2. Set **Fixed image size** to 1, 2, 4, 8, 16 or 32 MiB. The default is 4 MiB. Enter a strong master password, configure the optional supplemental check and select **Create Vault**. Store the credentials safely. There is no password reset service.
3. Use **New Vault Note** for a protected document. **Save** and **Lock Vault** keep the exact image size. Lock hides the documents and closes the session. To return, choose **Unlock Vault**, enter the password and any configured code, then press Return. Qmacs authenticates and decrypts the image in memory before showing the documents.

The image is a single `vault.qmacs` file for the editor. It has no Finder volume, system mount point or VeraCrypt compatibility. Ordinary **Files** documents remain separate. Allow for encryption and document metadata when choosing the capacity. Each changed save rewrites the entire image. Remote providers may transfer or retain whole revisions.

Update all devices to 0.4.0 or later before switching formats. To convert a v2 archive on the Mac, unlock it, select **Unlocked Vault** or **Settings → Security**, choose the size and confirm **Convert to PQC Image…**. Opening or editing a v2 archive alone keeps its previous format. Conversion preserves the old encrypted file in `vault.qmacs.backup` until the next replacement. Keep a separate backup for longer retention. A failed conversion leaves the current file intact.

If an image fills up, shorten the contents and retry. On the Mac, **Save Encrypted Copy and Lock…** can also create a separate recovery image using the next available capacity that fits, up to 32 MiB. Reopen the new folder explicitly. The source image stays unchanged. On iOS keep the app running if the last edits could only be held in memory, then unlock, shorten and save.

## Local Configuration

App configuration is stored in the user's actual `~/.qmacs/config.json`. It includes the default files directory, vault location, appearance settings, and auto-lock interval. A sandboxed app can gain access through **Settings → Allow ~/.qmacs Access**. The app also keeps its configuration bookmark and the vault selection in its private preferences so the chosen folder can be reopened across launches.

For syncing, enable iCloud Drive on both devices with the same Apple Account. Choose **Qmacs → Choose Vault Folder** to open another folder, or **Qmacs → Use iCloud Drive** to return to the shared vault. The Mac preserves a previously chosen folder and an existing legacy local vault on upgrade. Switching locations opens the vault at the destination and leaves the original in place. If iCloud is unavailable, you can retry in the vault view or choose a folder.

Ordinary Files documents and their local recovery drafts are plaintext. Vault documents use encrypted `vault.qmacs` storage and separately encrypted recovery drafts.

Use **Rename / Move…** to change the name of a saved local file. Its type and tags follow the filename. Vault documents retain their editable titles, types, and tags inside the encrypted vault.

Locking an unchanged vault leaves its file and previous backup untouched. If a changed vault cannot be saved, Qmacs hides the documents and holds the edits for this session. Unlock with the original password and configured supplemental check, then retry Save or choose **Save Encrypted Copy and Lock…**. This creates a separate vault folder you can reopen with **Choose Folder**. Ordinary Quit waits for pending changes. After an unexpected exit, **Review Drafts** offers the last completed checkpoint. Local documents open as unsaved copies. Recovered vault edits require the original credentials and are saved to a separate encrypted vault. Edits made since the last checkpoint can be lost.

Text files preserve their supported original encoding and byte-order marker: UTF-8, or BOM-marked UTF-16/UTF-32 in either byte order. Ambiguous unmarked non-UTF-8 and binary content are rejected rather than silently converted. Saving checks the current disk content signature; detected external changes require a separate replace confirmation, and another disk change after confirmation is rejected rather than overwritten.

Drafts are written in the background under the app’s Application Support directory, starting about 750 ms after an edit. A running session keeps exclusive access to its own drafts. The app removes completed drafts after Save or confirmed Discard. If a checkpoint fails, the editor shows the error.

Use **Run Current Lisp Document** (⌘↩) to evaluate the current text of an open Lisp document, including unsaved edits. Results appear below the editor in document order. If a form fails, its starting line appears with the error. **Run Lisp** (⌘⇧R) evaluates the separate query in Settings.

## Build And Run

```bash
./script/build_and_run.sh
```

The script resolves the repository from its own path and can be invoked from another working directory. It checks the toolchain, compiles, stages, and verifies signatures before asking a running app to quit normally. Signing uses a generated directory in `/private/tmp` to avoid external-filesystem AppleDouble sidecars interfering with code signing. The signed bundle is copied without extended attributes into a generated `dist` directory, where only its `._*` sidecars are removed and the signatures are checked again. Source metadata is preserved. If the user cancels quit or an earlier step fails, it stops without sending a termination signal or replacing the previous running bundle.

Build without requesting quit or launching:

```bash
./script/build_and_run.sh --build-only
```

To test the shared iPhone vault on a Mac, supply a signing identity and its matching macOS provisioning profile with iCloud Documents enabled:

```bash
APP_SIGN_IDENTITY='Developer ID Application' PROVISIONING_PROFILE_PATH='/path/to/Qmacs.provisionprofile' ./script/build_and_run.sh --build-only
```

An ad hoc build supports manually chosen folders. The signed build can also open the default iCloud container.

This always writes a unique `dist/Qmacs Editor Build-<pid>-<random>.app`, without querying or changing running processes. The output path is printed by the script. Launching modes stop safely if process-list access fails, rather than treating an unknown result as a closed app.

Optional `SWIFT_BUILD_SYSTEM=native|swiftbuild` and `SWIFT_SCRATCH_PATH=/absolute/build/path` apply consistently to the Swift compilation, output-path query, and `qmacs_test` helper. For a workspace where the default build engine cannot write release diagnostics, a separate native build directory can be selected:

```bash
SWIFT_BUILD_SYSTEM=native SWIFT_SCRATCH_PATH=/private/tmp/qmacs-implementation-build ./script/build_and_run.sh --build-only
```

When a restricted executor rejects SwiftPM's own `sandbox-exec` launch, the explicit opt-in `SWIFT_DISABLE_SANDBOX=1` adds `--disable-sandbox` to Swift build commands and `qmacs_test`. It is off by default and changes only the compiler/build-process sandbox; the resulting application retains its App Sandbox entitlements.

Build, launch, and verify the process:

```bash
./script/build_and_run.sh --verify
```

`--debug`, `--logs`, and `--telemetry` remain available. Process verification does not establish that editing, persistence, or vault workflows pass; those require tests and UI checks.

## App Store Assets

Validate existing App Store assets:

```bash
./script/validate_app_store_assets.sh
```

The validator checks image dimensions and opacity, plist syntax, and sandbox entitlement values. It does not prove screenshot authenticity or App Review readiness. Historical generated interface images are illustrations; real release screenshots must be captured and reviewed before submission. Candidate packaging never redraws them.

The packaging entrypoint is `./script/build_app_store_candidate.sh`. It requires `APP_SIGN_IDENTITY`, `INSTALLER_SIGN_IDENTITY`, a matching `PROVISIONING_PROFILE_PATH`, a unique positive `BUILD_NUMBER`, and an explicit export-compliance setting. Set `ITS_APP_USES_NON_EXEMPT_ENCRYPTION=questionnaire` to answer in App Store Connect for the uploaded build, or use `true` or `false` according to a completed assessment. Both local and candidate builds use the same plist generator. Local builds omit the export-compliance key unless explicitly supplied; the scripts do not decide whether an exemption applies. The current app version is `0.4.0`, build `7` on macOS and `3` on iOS.

Candidate staging uses a unique `/private/tmp` directory, signs nested code first, verifies the app and installer package, and checks the copied installer package before publishing it in `dist`. It does not quit a running app. Staged app binaries remove workspace and developer-tool runtime search paths, using the bundled Rust library rather than the source checkout.

For the published version and supported devices, see [Qmacs Editor on the App Store](https://apps.apple.com/app/qmacs-editor/id6787904918).

## Validation

```bash
cargo test --locked --manifest-path CoreRust/Cargo.toml
cargo clippy --locked --manifest-path CoreRust/Cargo.toml --all-targets -- -D warnings
bash -c 'source script/build_common.sh; qmacs_test'
node --test Tests/web-ui.test.mjs Tests/build-safety.test.mjs
npm run build
```

Run `./script/build_and_run.sh --build-only` before `qmacs_test` so the Swift bridge can link the Rust release library. The helper accepts the same optional Swift environment variables described above. Run `npm ci` before the website build. The [iOS guide](iOS/README.md#build-and-test) covers the XCFramework and the simulator tests.

## Security Status

ML-KEM-1024 participates in v3 image key derivation. XChaCha20-Poly1305 encrypts and authenticates all documents, private metadata and unused space. The password unlocks the encapsulation secret through a protected private seed. An attacker with the file can still try candidate passwords offline. The format has not undergone independent security review. See [Security model](docs/SECURITY_MODEL.md) and [Technical specification](docs/TECHNICAL_SPECIFICATION.md).

## License

Qmacs Editor is distributed under the Quantum General Public License (QGPL) v3.0. The canonical license text is published at https://qgpl.org/.
