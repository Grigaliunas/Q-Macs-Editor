import SwiftUI

struct PasswordStrengthLine: View {
    let strength: PasswordStrength

    var body: some View {
        Label(
            strength.summary,
            systemImage: strength.isStrong ? "checkmark.shield" : "exclamationmark.triangle"
        )
        .font(.caption)
        .foregroundStyle(strength.isStrong ? .green : .secondary)
    }
}

struct MFAUnlockField: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        if store.showUnlockCode {
            SecureField(store.mfaUnlockPrompt, text: $store.mfaCode)
                .textFieldStyle(.roundedBorder)
                .onSubmit { store.unlock() }
        }
    }
}

struct VaultImageOptions: View {
    @Bindable var store: WorkspaceStore
    @State private var confirmConversion = false

    var body: some View {
        if store.canCreateVault || store.canConvertVaultToImage {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Fixed image size", selection: $store.newVaultImageSizeMiB) {
                    ForEach(VaultMetadata.imageSizesMiB, id: \.self) { size in
                        Text("\(size) MiB").tag(size)
                    }
                }
                .pickerStyle(.menu)
                Text("ML-KEM-1024 protects the key. XChaCha20-Poly1305 encrypts the contents. The size includes encryption overhead and cannot be changed after creation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.canConvertVaultToImage {
                    Button("Convert to PQC Image…") { confirmConversion = true }
                        .alert("Convert this vault to a \(store.newVaultImageSizeMiB) MiB image?", isPresented: $confirmConversion) {
                            Button("Convert") { Task { await store.convertVaultToImage() } }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Qmacs will replace vault.qmacs with an image containing all current edits. The previous file replaces vault.qmacs.backup until the next save. Update Qmacs on all devices before converting. Older versions cannot open this image.")
                        }
                }
            }
        } else if !store.isLocked, let size = store.vaultMetadata?.imageSizeMiB {
            LabeledContent("Image", value: "\(size) MiB · ML-KEM-1024 + XChaCha20-Poly1305")
        }
    }
}

struct MFASetupControls: View {
    @Bindable var store: WorkspaceStore
    var includeApplyButton = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("MFA Method", selection: $store.selectedMFAMethod) {
                ForEach(VaultMFAMethod.allCases) { method in
                    Text(method.title)
                        .tag(method)
                }
            }
            .pickerStyle(.menu)

            Text(store.selectedMFAMethod.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            switch store.selectedMFAMethod {
            case .none:
                EmptyView()
            case .totp:
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Secret", value: store.totpSetupSecret)
                    LabeledContent("URI", value: store.totpSetupURI)

                    TextField("Current TOTP Code", text: $store.mfaCode)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        store.regenerateTOTPSecret()
                    } label: {
                        Label("Regenerate TOTP", systemImage: "arrow.clockwise")
                    }
                }
                .textSelection(.enabled)
            case .securityKey:
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("Security Key Code", text: $store.securityKeySetupCode)
                        .textFieldStyle(.roundedBorder)

                    Text("Use a high-entropy key code, such as a YubiKey static password slot.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if includeApplyButton {
                Button {
                    store.configureMFA()
                } label: {
                    Label("Apply MFA", systemImage: "person.badge.key")
                }
                .disabled(store.isLocked)
            }
        }
    }
}
