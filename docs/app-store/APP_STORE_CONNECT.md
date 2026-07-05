# App Store Connect Submission Pack

This file captures the current App Store Connect inputs for Q-Macs Editor.

## Apple Requirements Checked

- Mac screenshots: App Store Connect requires one to ten `.jpeg`, `.jpg`, or `.png` screenshots. Mac screenshots must use a 16:10 size such as 1280 x 800, 1440 x 900, 2560 x 1600, or 2880 x 1800 pixels.
- App icon: Apple expects the app icon to be added through Icon Composer or app icon assets in the app build before uploading the build.
- Privacy manifest: App Store submissions must include privacy manifest information for required reason APIs. This app declares app-local UserDefaults usage with reason `CA92.1`.
- Mac App Store sandbox: Mac App Store distribution requires App Sandbox. Q-Macs uses user-selected read/write file access so native Open, Save, Save As, and Rename/Move panels can read and write only locations the user explicitly chooses.
- Export compliance: This app implements encryption, so App Store Connect export compliance questions must be answered before TestFlight or App Review submission.

## Generated Assets

Run:

```bash
./script/generate_app_store_assets.swift
./script/validate_app_store_assets.sh
```

Outputs:

- `AppStore/Icons/AppIcon-1024.png`
- `Sources/QMacsEditor/Resources/AppIcon.icns`
- `AppStore/Screenshots/en-US/mac-01-editor.png`
- `AppStore/Screenshots/en-US/mac-02-crypto-dashboard.png`
- `AppStore/Screenshots/en-US/mac-03-lisp-workflows.png`
- `AppStore/Screenshots/en-US/mac-04-lock-screen.png`
- `AppStore/Screenshots/en-US/mac-05-settings.png`

## App Information

- Name: Q-Macs Editor
- Subtitle: Encrypted programmable notes
- Bundle ID: `org.qgpl.qmacs.editor`
- SKU: `qmacs-editor-macos`
- Primary language: English (U.S.)
- Primary category: Productivity
- Secondary category: Developer Tools
- Version: 0.1.0
- Build: 1
- Copyright: Copyright 2026 Q-Macs Editor contributors.
- License: QGPL v3.0

## Product Page Copy

Promotional text:

Post-quantum-minded encrypted notes, Lisp automation, and offline-first knowledge work in one native Mac workspace.

Description:

Q-Macs Editor is a native macOS workspace for encrypted notes, structured knowledge, and programmable workflows.

The app combines a distraction-free SwiftUI editor with a Rust cryptographic core and an embedded Lisp evaluator. Create encrypted buffers, keep an offline-first local vault, query your workspace with small scripts, and prepare resilient notes without depending on external services.

Current cryptographic storage uses Argon2id key derivation and XChaCha20-Poly1305 authenticated encryption. Q-Macs Editor is designed around post-quantum security boundaries, with ML-KEM and ML-DSA integration planned for device sync and signed packages.

Key features:

- Native macOS editor with sidebar, inspector, settings, and keyboard commands
- Editable Files section plus a master-password encrypted Vault section
- Vault folder selection with `~/.qmacs` as the default local location
- Master password change by encrypted verifier rotation and full vault re-encryption
- Password strength enforcement before vault creation and password rotation
- MFA with TOTP or security-key code verification
- Embedded Lisp queries for buffer titles, tags, and word counts
- RQmod syntax buffers for post-quantum risk/audit models
- Light, Dark, Q-Macs, and custom JSON editor themes
- Clear cryptographic status surfaces
- No account required and no network sync in the current build

Keywords:

encrypted notes,privacy,markdown,lisp,editor,offline,vault,security,rqmod,theme

Support URL:

https://q-macs-editor.vercel.app/

Marketing URL:

https://q-macs-editor.vercel.app/

Privacy Policy URL:

https://q-macs-editor.vercel.app/privacy.html

## App Privacy Answers

Data collection:

- The current app build does not collect data from users and does not transmit analytics, identifiers, diagnostics, or content to a developer-controlled server.
- The master password is not stored. The local vault stores an Argon2id + XChaCha20-Poly1305 encrypted verifier and re-encrypts vault data when the master password is changed.
- MFA secrets are local. TOTP secrets are encrypted in the vault file, and security-key code mode stores only an encrypted verifier.

Tracking:

- No tracking.

Required reason APIs:

- UserDefaults: used only for app-specific settings, declared in `PrivacyInfo.xcprivacy` with `CA92.1`.

## Export Compliance Notes

Q-Macs Editor contains and implements encryption:

- Argon2id key derivation
- XChaCha20-Poly1305 authenticated encryption
- Argon2id verifier for master password validation without plaintext password storage
- TOTP MFA secret encryption and security-key code verifier support
- Planned hybrid X25519 + ML-KEM sync key exchange
- Planned ML-DSA signature verification

Do not mark the app as if it contains no encryption. Answer the App Store Connect encryption questionnaire and attach documentation if Apple determines it is required.

## Review Notes

Suggested review note:

Q-Macs Editor is an offline-first encrypted editor. No account, server, or network connection is required for review. Seed file buffers are editable immediately. To test encrypted vault behavior, select the locked Vault row, enter a strong master password, choose MFA method None/TOTP/Security Key, and click Create Vault. For TOTP, enter the shown secret in an authenticator app and enter the current code before creating the vault. The default vault folder is `~/.qmacs`, and the folder can be changed in Settings or the Vault inspector. To test password change, unlock the vault, enter a new strong password and confirmation, then click Change Password. Themes and syntax mode can be changed in Settings > Appearance.

## Build Upload

Local debug verification:

```bash
./script/build_and_run.sh --verify
```

Real App Store package build requires Apple Developer signing assets:

```bash
APP_SIGN_IDENTITY="Apple Distribution: Example, Inc. (TEAMID)" \
INSTALLER_SIGN_IDENTITY="3rd Party Mac Developer Installer: Example, Inc. (TEAMID)" \
PROVISIONING_PROFILE_PATH="/path/to/profile.provisionprofile" \
./script/build_app_store_candidate.sh
```

The script produces:

- `dist/QMacsEditor-AppStore.pkg`

Upload that package through Xcode Organizer or Transporter after signing and export compliance are complete.
