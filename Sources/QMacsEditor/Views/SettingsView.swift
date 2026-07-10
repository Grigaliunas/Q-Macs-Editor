import SwiftUI

struct SettingsView: View {
    @Bindable var store: WorkspaceStore
    @AppStorage("syncEnabled") private var syncEnabled = false
    @AppStorage("pqcOnlySync") private var pqcOnlySync = true
    @AppStorage("autoLockMinutes") private var autoLockMinutes = 10.0

    var body: some View {
        TabView {
            Form {
                Section("Security") {
                    Toggle("PQC-only sync", isOn: $pqcOnlySync)
                    Toggle("Network sync", isOn: $syncEnabled)
                    Slider(value: $autoLockMinutes, in: 1...60, step: 1) {
                        Text("Auto-lock")
                    } minimumValueLabel: {
                        Text("1m")
                    } maximumValueLabel: {
                        Text("60m")
                    }
                    Text("\(Int(autoLockMinutes)) minutes")
                        .foregroundStyle(.secondary)
                }

                Section("Core") {
                    LabeledContent("Version", value: store.coreVersion)
                    LabeledContent("Symmetric", value: store.cryptoManifest.symmetric)
                    LabeledContent("KDF", value: store.cryptoManifest.kdf)
                }

                Section("Vault") {
                    LabeledContent("Default", value: "~/.qmacs")
                    LabeledContent("Folder", value: store.vaultDirectoryDisplayPath)
                    LabeledContent("File", value: store.vaultExists ? "vault.qmacs" : "Not created")
                    LabeledContent("Password", value: store.vaultPasswordStorageSummary)
                    LabeledContent("MFA", value: store.vaultMFASummary)
                    LabeledContent("Rotations", value: "\(store.vaultRotationCount)")

                    HStack {
                        Button {
                            store.unlock()
                        } label: {
                            Label("Unlock", systemImage: "lock.open")
                        }
                        .disabled(!store.isLocked || !store.vaultExists)

                        Button {
                            store.createVault()
                        } label: {
                            Label("Create", systemImage: "externaldrive.badge.plus")
                        }
                        .disabled(!store.isLocked || store.vaultExists)
                    }

                    HStack {
                        Button {
                            store.saveEncryptedVault()
                        } label: {
                            Label("Save Vault", systemImage: "square.and.arrow.down")
                        }
                        .disabled(store.isLocked)

                        Button {
                            store.lock()
                        } label: {
                            Label("Lock", systemImage: "lock")
                        }
                        .disabled(store.isLocked)
                    }

                    HStack {
                        Button {
                            store.chooseVaultDirectory()
                        } label: {
                            Label("Choose Folder", systemImage: "folder")
                        }

                        Button {
                            store.resetVaultDirectory()
                        } label: {
                            Label("Use Default", systemImage: "house")
                        }
                    }
                }

                Section("Master Password") {
                    SecureField("Current Master Password", text: $store.masterPassword)
                    PasswordStrengthLine(strength: store.masterPasswordStrength)

                    MFAUnlockField(store: store)

                    SecureField("New Master Password", text: $store.newMasterPassword)
                        .disabled(store.isLocked)
                    PasswordStrengthLine(strength: store.newMasterPasswordStrength)
                        .opacity(store.newMasterPassword.isEmpty ? 0.55 : 1)

                    SecureField("Confirm New Password", text: $store.confirmNewMasterPassword)
                        .disabled(store.isLocked)

                    Button {
                        store.changeMasterPassword()
                    } label: {
                        Label("Change Password", systemImage: "key.horizontal")
                    }
                    .disabled(store.isLocked || store.newMasterPassword.isEmpty)

                    Text("Qmacs never stores the master password. It stores an encrypted Argon2id verifier and re-encrypts vault.qmacs when the password changes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("MFA") {
                    MFASetupControls(store: store)
                }
            }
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
                            store.deleteSelectedBuffer()
                        } label: {
                            Label("Close Buffer", systemImage: "xmark.circle")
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
