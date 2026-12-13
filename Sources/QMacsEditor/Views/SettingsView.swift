import SwiftUI

struct SettingsView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        TabView {
            Form {
                Section("Security") {
                    Slider(value: $store.autoLockMinutes, in: 1...60, step: 1) {
                        Text("Auto-lock")
                    } minimumValueLabel: {
                        Text("1m")
                    } maximumValueLabel: {
                        Text("60m")
                    }
                    Text("\(Int(store.autoLockMinutes)) minutes")
                        .foregroundStyle(.secondary)
                }

                Section("Core") {
                    LabeledContent("Version", value: store.coreVersion)
                    LabeledContent("Symmetric", value: store.cryptoManifest.symmetric)
                    LabeledContent("KDF", value: store.cryptoManifest.kdf)
                }

                Section("Vault") {
                    LabeledContent("Default", value: "iCloud Drive › Qmacs Editor")
                    LabeledContent("Folder", value: store.vaultDirectoryDisplayPath)
                    LabeledContent("File", value: store.vaultFileStatus)
                    if store.displayedVaultMetadata != nil {
                        LabeledContent("Password", value: store.vaultPasswordStorageSummary)
                        LabeledContent("Rotations", value: "\(store.vaultRotationCount)")
                    }
                    if store.canUnlockVault {
                        LabeledContent("MFA", value: store.vaultMFASummary)
                    }
                    if store.canConvertVaultToImage {
                        LabeledContent("Format", value: store.vaultStatusDetail)
                    }
                    VaultImageOptions(store: store)
                    if store.isLocked {
                        if store.canUnlockVault || store.canCreateVault {
                            SecureField("Master Password", text: $store.masterPassword)
                                .onSubmit { if store.canUnlockVault { store.unlock() } }
                        }
                        if store.canUnlockVault {
                            MFAUnlockField(store: store)
                            Button { store.unlock() } label: {
                                Label("Unlock", systemImage: "lock.open")
                            }
                        } else if store.canCreateVault {
                            PasswordStrengthLine(strength: store.masterPasswordStrength)
                            MFASetupControls(store: store, includeApplyButton: false)
                            Button { store.createVault() } label: {
                                Label("Create", systemImage: "externaldrive.badge.plus")
                            }
                        }
                    } else {
                        HStack {
                            Button { store.saveEncryptedVault() } label: {
                                Label("Save Vault", systemImage: "square.and.arrow.down")
                            }
                            Button { store.lock() } label: {
                                Label("Lock", systemImage: "lock")
                            }
                        }
                    }
                    Text(store.isBusy ? store.operationDescription : store.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack {
                        Button {
                            store.chooseVaultDirectory()
                        } label: {
                            Label("Choose Folder", systemImage: "folder")
                        }

                        Button {
                            if store.usesICloudVault { Task { await store.refreshCloudVault() } }
                            else { store.resetVaultDirectory() }
                        } label: {
                            Label(store.usesICloudVault ? "Refresh iCloud Drive" : "Use iCloud Drive", systemImage: "icloud")
                        }
                        .disabled(store.usesICloudVault && !store.isLocked)
                    }
                    .disabled(store.hasLockedDraft)
                }

                if !store.isLocked {
                    Section("Master Password") {
                        SecureField("New Master Password", text: $store.newMasterPassword)
                        PasswordStrengthLine(strength: store.newMasterPasswordStrength)
                            .opacity(store.newMasterPassword.isEmpty ? 0.55 : 1)

                        SecureField("Confirm New Password", text: $store.confirmNewMasterPassword)

                        Button {
                            store.changeMasterPassword()
                        } label: {
                            Label("Change Password", systemImage: "key.horizontal")
                        }
                        .disabled(store.newMasterPassword.isEmpty)

                        Text("Qmacs never stores the master password. It stores an encrypted Argon2id verifier and re-encrypts vault.qmacs when the password changes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section("Supplemental Unlock Check") {
                        Text("Additional local unlock check. It does not provide independent protection if someone has both the vault file and master password.").font(.caption).foregroundStyle(.secondary)
                        MFASetupControls(store: store)
                    }
                }
            }
            .disabled(store.isBusy)
            .formStyle(.grouped)
            .tabItem {
                Label("Security", systemImage: "lock.shield")
            }

            Form {
                Section("Selected Buffer") {
                    LabeledContent("Title", value: store.selectedBuffer?.title ?? "None")
                    LabeledContent("Type", value: store.selectedBufferFileTypeSummary)
                    LabeledContent("Location", value: store.selectedBuffer?.location.title ?? "None")
                    LabeledContent("Path", value: store.selectedBufferPathSummary)
                    LabeledContent("Words", value: "\(store.selectedBufferWordCount)")
                    LabeledContent("Lines", value: "\(store.selectedBufferLineCount)")
                    LabeledContent("Characters", value: "\(store.selectedBufferCharacterCount)")
                }

                Section("Default File Folder") {
                    LabeledContent("Folder", value: store.defaultFilesDirectoryPath)
                    Button("Choose Folder…") { store.chooseDefaultFilesDirectory() }
                    Button("Use Documents") { store.resetDefaultFilesDirectory() }
                    LabeledContent("Configuration", value: store.configurationPath)
                    Button("Allow ~/.qmacs Access…") { store.authorizeConfigurationDirectory() }
                        .disabled(!store.isLocked || store.hasLockedDraft)
                    Text("New Markdown files use this folder in Save As. Local files are separate from vault.qmacs.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Local Files") {
                    Picker("New Type", selection: $store.newFileKind) {
                        ForEach(BufferKind.allCases) { kind in
                            Label("\(kind.title) \(kind.fileExtensionLabel)", systemImage: kind.systemImage)
                                .tag(kind)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack {
                        Button {
                            store.createBuffer(kind: store.newFileKind)
                        } label: {
                            Label("New File", systemImage: "plus")
                        }

                        Button {
                            store.openTextFiles()
                        } label: {
                            Label("Open File", systemImage: "folder")
                        }
                    }

                    HStack {
                        Button {
                            store.saveSelectedBuffer()
                        } label: {
                            Label("Save", systemImage: "square.and.arrow.down")
                        }
                        .disabled(store.selectedBuffer == nil)

                        Button {
                            store.saveSelectedBufferAs()
                        } label: {
                            Label("Save As", systemImage: "square.and.arrow.down.on.square")
                        }
                        .disabled(store.selectedBuffer?.location != .file)

                        Button {
                            store.renameOrMoveSelectedFile()
                        } label: {
                            Label("Rename / Move", systemImage: "rectangle.and.pencil.and.ellipsis")
                        }
                        .disabled(store.selectedBuffer?.location != .file)
                    }

                    HStack {
                        Button {
                            store.duplicateSelectedBuffer()
                        } label: {
                            Label("Duplicate", systemImage: "doc.on.doc")
                        }
                        .disabled(store.selectedBuffer == nil)

                        Button(role: .destructive) {
                            store.closeSelectedBuffer()
                        } label: {
                            Label("Close Document", systemImage: "xmark.circle")
                        }
                        .disabled(store.selectedBuffer == nil)

                        Button(role: .destructive) {
                            store.moveSelectedFileToTrash()
                        } label: {
                            Label("Move to Trash", systemImage: "trash")
                        }
                        .disabled(!store.selectedBufferHasSourceFile)
                    }
                }

                Section("Vault Buffers") {
                    Picker("New Vault Type", selection: $store.newVaultBufferKind) {
                        ForEach(BufferKind.allCases) { kind in
                            Label(kind.title, systemImage: kind.systemImage)
                                .tag(kind)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack {
                        Button {
                            store.createVaultBuffer(kind: store.newVaultBufferKind)
                        } label: {
                            Label("New Vault Buffer", systemImage: "externaldrive.badge.plus")
                        }
                        .disabled(store.isLocked)
                    }

                    Text("Vault buffers are not saved as separate files. They are written only inside vault.qmacs when the vault is saved or locked.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(store.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(store.isBusy)
            .formStyle(.grouped)
            .tabItem {
                Label("Files", systemImage: "folder")
            }

            Form {
                Section("Editor") {
                    Picker("Theme", selection: themeBinding) {
                        ForEach(store.availableThemes) { theme in
                            Text(theme.name)
                                .tag(theme.id)
                        }
                    }
                    .pickerStyle(.menu)

                    ThemeSwatchStrip(theme: store.selectedTheme)

                    LabeledContent("Mode", value: store.selectedTheme.isDark ? "Dark" : "Light")
                }

                Section("Syntax") {
                    Picker("Syntax", selection: syntaxBinding) {
                        ForEach(store.availableSyntaxes) { syntax in
                            Text(syntax.title)
                                .tag(syntax.id)
                        }
                    }
                    .pickerStyle(.menu)

                    LabeledContent("Active", value: store.activeSyntaxProfile.title)
                    SyntaxSampleLine(profile: store.activeSyntaxProfile, theme: store.selectedTheme)
                }

                Section("Custom Theme JSON") {
                    TextEditor(text: $store.customThemeJSON)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 190)
                        .padding(6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                    HStack {
                        Button {
                            store.applyCustomThemeJSON()
                        } label: {
                            Label("Apply", systemImage: "checkmark.circle")
                        }

                        Button {
                            store.resetCustomThemeTemplate()
                        } label: {
                            Label("Template", systemImage: "doc.text")
                        }
                    }

                    Text(store.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(store.isBusy)
            .formStyle(.grouped)
            .tabItem {
                Label("Appearance", systemImage: "paintpalette")
            }

            Form {
                Section("Lisp") {
                    TextEditor(text: $store.lispScript)
                        .font(.system(.caption, design: .monospaced))
                        .frame(minHeight: 130)
                        .padding(6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                    Button {
                        store.runLisp()
                    } label: {
                        Label("Run Lisp", systemImage: "play.fill")
                    }

                    Text(store.lispOutput.isEmpty ? " " : store.lispOutput)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }

                Section("RQmod") {
                    Button {
                        store.validateSelectedRqmod()
                    } label: {
                        Label("Validate Selected Buffer", systemImage: "checkmark.seal")
                    }
                    .disabled(store.selectedBuffer?.kind != .rqmod)

                    LabeledContent("Model", value: store.rqmodValidation.auditName ?? "Not detected")
                    LabeledContent("Status", value: store.rqmodValidation.valid ? "Valid" : "Needs review")
                    LabeledContent("Sections", value: store.rqmodValidation.sections.joined(separator: ", "))
                    LabeledContent("Outputs", value: store.rqmodValidation.artifacts.joined(separator: ", "))
                }

                Section("Core Manifest") {
                    LabeledContent("Core", value: store.coreVersion)
                    LabeledContent("Data", value: store.cryptoManifest.symmetric)
                    LabeledContent("KDF", value: store.cryptoManifest.kdf)
                    LabeledContent("KEM", value: store.cryptoManifest.kem)
                    LabeledContent("Signatures", value: store.cryptoManifest.signatures)
                    LabeledContent("Storage", value: store.cryptoManifest.storage)
                    LabeledContent("Lisp", value: store.cryptoManifest.lispCore)
                    LabeledContent("RQmod", value: store.cryptoManifest.rqmod)
                }
            }
            .disabled(store.isBusy)
            .formStyle(.grouped)
            .tabItem {
                Label("Extensions", systemImage: "puzzlepiece.extension")
            }
        }
        .padding(20)
        .frame(
            minWidth: 640,
            idealWidth: 700,
            maxWidth: 900,
            minHeight: 520,
            idealHeight: 680,
            maxHeight: .infinity
        )
        .preferredColorScheme(store.selectedTheme.preferredColorScheme)
    }

    private var themeBinding: Binding<String> {
        Binding {
            store.selectedThemeID
        } set: { value in
            store.selectTheme(value)
        }
    }

    private var syntaxBinding: Binding<String> {
        Binding {
            store.selectedSyntaxID
        } set: { value in
            store.selectSyntax(value)
        }
    }
}
