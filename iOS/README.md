# Qmacs Editor for iPhone and iPad

The iOS 17+ app and Qmacs Editor for Mac use the same encrypted vault in iCloud Drive by default. Sign in with the same Apple Account on both devices and enable iCloud Drive. If the Mac already uses a local vault, choose **Qmacs → Use iCloud Drive** on the Mac to open the iPhone vault. You can create, search and edit notes on either platform.

**Text Files** also opens a UTF-8 editor for ordinary files in Files. Use **Save** or **Save a Copy…** to write those documents as plain text. Vault notes are saved automatically in the encrypted `.qmacs` file.

## Create and unlock an image

Version 0.4.0 creates a fixed-size `vault.qmacs` file. Select 1, 2, 4, 8, 16 or 32 MiB at creation. The default is 4 MiB. The file includes encryption and document metadata, leaving slightly less space for notes. Each save rewrites the full encrypted image, including when syncing to a remote provider. If the image fills up, shorten your notes and save again. When a recovery checkpoint cannot fit, keep the app running and unlock with the same credentials to recover the edits held in memory.

**Unlock Vault** authenticates and decrypts the selected image or a pending recovery checkpoint. If the vault requires a supplemental code, enter it when prompted. Qmacs opens the contents inside the editor. Older v2 vaults retain their original format on save. Update each device to 0.4.0 or later before sharing a new image or converting a vault on the Mac.

## Choose a vault location

The default is **iCloud Drive → Qmacs Editor → vault.qmacs**. Open **Sync Settings** to choose another location. When the destination is empty, **Copy Previous Vault Here** copies the previously opened encrypted vault. **Create Vault** starts a separate vault with its own password.

| Location | Setup and sync behavior |
| --- | --- |
| iCloud Drive | Sign in to iCloud and enable iCloud Drive. The system transfers the file between devices using the same Apple Account. If iCloud is unavailable, the app offers a retry or a location choice. |
| Google Drive or Dropbox | Install and sign in to the provider's app. Enable it under **Files → Browse → Locations**. In Qmacs, pick the existing `.qmacs` file or a writable folder in that provider. The provider handles cloud transfer. |
| Git → GitHub Repository | Enter the owner, repository, existing branch and a relative `.qmacs` path. Use a fine-grained GitHub token with **Contents: Read and write** for that repository. Each successful save commits the encrypted vault to the chosen branch. |
| Git → Git Working Copy in Files | Select a checked-out file or folder exposed by a Git client such as Working Copy. Pull before editing. Commit and push the changes in that client. This also supports repositories hosted outside GitHub. |
| Other Files location | Select an existing vault or writable folder. A folder under **On My iPhone** or **On My iPad** keeps a device-local copy. Remote folders use the selected Files provider. |

The editor autosaves changes. **Check for Changes** reloads the remote revision when you have no pending edits. A save that detects a competing revision preserves your edits for recovery. Use **Export Encrypted Copy…** before discarding them and reopening the other version.

## Build and test

Use Xcode with an iOS SDK and a Rust toolchain with Cargo. From the repository root, build the shared Rust library for the device and simulator, then open the project.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
./script/build_ios_core.sh
open iOS/QmacsMobile.xcodeproj
```

Select **QmacsMobile** and an iPhone or iPad simulator. Run the app with **Product → Run** and the unit tests with **Product → Test**. The build script generates `iOS/Frameworks/CQMacsCore.xcframework`. If you change the target definitions in `iOS/project.yml`, regenerate the project with `xcodegen generate --spec iOS/project.yml`.

For private testing on a physical device, configure signing for `org.qgpl.qmacs.editor` with the development team that owns the app. Enable the **iCloud Documents** capability for the App ID, associate `iCloud.org.qgpl.qmacs.editor`, and use a provisioning profile containing those entitlements. Verify live iCloud sync by editing a disposable vault on one signed device and reopening it on another. Google Drive, Dropbox and Git round trips also require accounts with access to the chosen location. The automated tests use temporary storage and simulated GitHub responses.

## Data handling

New vault images use Argon2id for password derivation, ML-KEM-1024 for key encapsulation and XChaCha20-Poly1305 for authenticated encryption. Use a strong master password. The provider can see the file name, image format, size and revisions. The image encrypts note contents and unlock configuration. Older v2 files also expose the unlock configuration and use Argon2id and XChaCha20-Poly1305 without ML-KEM.

A Git repository keeps previous committed copies. The vault password stays in memory while editing. Recovery checkpoints are encrypted on the device. GitHub credentials are stored in the device-only Keychain, and Files locations use security-scoped bookmarks.
