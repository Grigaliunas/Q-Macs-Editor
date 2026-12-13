import SwiftUI

struct LockView: View {
    @Bindable var store: WorkspaceStore
    @FocusState private var passwordFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: store.isLocked ? "lock.shield" : "lock.open")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text(store.isLocked ? "Encrypted Vault" : "Unlocked Vault")
                    .font(.title.bold())

                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Folder", value: store.vaultDirectoryDisplayPath)
                    LabeledContent("File", value: store.vaultFileStatus)
                    if store.canUnlockVault {
                        LabeledContent("MFA", value: store.vaultMFASummary)
                    }
                    if !store.isLocked {
                        LabeledContent("Documents", value: "\(store.buffers.filter { $0.location == .vault }.count)")
                        if store.canConvertVaultToImage {
                            LabeledContent("Format", value: store.vaultStatusDetail)
                        }
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .truncationMode(.middle)

                if store.isLocked {
                    lockedControls
                } else {
                    VaultImageOptions(store: store)
                    HStack {
                        Button {
                            store.createVaultBuffer()
                        } label: {
                            Label("New Vault Note", systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        Button { store.lock() } label: {
                            Label("Lock Vault", systemImage: "lock")
                        }
                    }
                }

                Text(store.isBusy ? store.operationDescription : store.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(store.isBusy)
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .defaultFocus($passwordFocused, true)
        .onChange(of: store.isBusy) { _, busy in
            if !busy && store.isLocked { passwordFocused = true }
        }
    }

    @ViewBuilder
    private var lockedControls: some View {
        if store.canUnlockVault || store.canCreateVault {
            SecureField("Master Password", text: $store.masterPassword)
                .textFieldStyle(.roundedBorder)
                .focused($passwordFocused)
                .onSubmit {
                    if store.canUnlockVault { store.unlock() }
                }

            if store.canUnlockVault {
                MFAUnlockField(store: store)
                Button {
                    store.unlock()
                } label: {
                    Label("Unlock Vault", systemImage: "lock.open")
                        .frame(width: 150)
                }
                .buttonStyle(.borderedProminent)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    PasswordStrengthLine(strength: store.masterPasswordStrength)
                    VaultImageOptions(store: store)
                    MFASetupControls(store: store, includeApplyButton: false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    store.createVault()
                } label: {
                    Label("Create Vault", systemImage: "externaldrive.badge.plus")
                        .frame(width: 150)
                }
                .buttonStyle(.borderedProminent)
            }
        }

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
        }
        .disabled(store.hasLockedDraft)

        if store.vaultExists && !store.hasLockedDraft {
            Button("Import Legacy Vault…") { store.importLegacyVault() }
        }
    }
}
