import SwiftUI

struct LockView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.secondary)

            Text("Encrypted Vault")
                .font(.system(size: 30, weight: .semibold))

            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Folder", value: store.vaultDirectoryDisplayPath)
                LabeledContent("File", value: store.vaultExists ? "vault.qmacs" : "Not created")
                LabeledContent("MFA", value: store.vaultMFASummary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .truncationMode(.middle)
            .frame(width: 420, alignment: .leading)

            SecureField("Master Password", text: $store.masterPassword)
                .textFieldStyle(.roundedBorder)
                .frame(width: 420)
                .onSubmit {
                    store.unlock()
                }

            PasswordStrengthLine(strength: store.masterPasswordStrength)
                .frame(width: 420, alignment: .leading)

            if store.vaultExists {
                MFAUnlockField(store: store)
                    .frame(width: 420)
            } else {
                MFASetupControls(store: store, includeApplyButton: false)
                    .frame(width: 420, alignment: .leading)
            }

            HStack {
                Button {
                    store.unlock()
                } label: {
                    Label("Unlock Vault", systemImage: "lock.open")
                        .frame(width: 150)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.vaultExists)

                Button {
                    store.createVault()
                } label: {
                    Label("Create Vault", systemImage: "externaldrive.badge.plus")
                        .frame(width: 150)
                }
                .disabled(store.vaultExists)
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
                    Label("Use ~/.qmacs", systemImage: "house")
                }
            }

            Text(store.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(width: 420)

            Text("Master password is not stored. Qmacs keeps only an encrypted Argon2id verifier inside vault.qmacs.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(width: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}
