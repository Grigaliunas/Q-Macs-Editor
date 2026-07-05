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
        if store.vaultRequiresMFA {
            SecureField(store.mfaUnlockPrompt, text: $store.mfaCode)
                .textFieldStyle(.roundedBorder)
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
