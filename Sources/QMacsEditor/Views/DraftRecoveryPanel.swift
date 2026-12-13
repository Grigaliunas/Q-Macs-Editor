import SwiftUI

struct DraftRecoveryPanel: View {
    let store: WorkspaceStore
    @State private var reviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = store.checkpointError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 6)
            }
            if !store.pendingCrashDrafts.isEmpty {
                Divider()
                HStack {
                    Label("Unsaved work from an earlier session", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Button("Review Drafts…") { reviewing = true }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
            }
        }
        .onChange(of: store.pendingCrashDrafts.isEmpty, initial: true) { _, empty in
            reviewing = !empty
        }
        .sheet(isPresented: $reviewing) {
            DraftRecoverySheet(store: store)
        }
    }
}

private struct DraftRecoverySheet: View {
    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var selection: DraftRecoveryItem.ID?
    @State private var password = ""
    @State private var code = ""
    @State private var confirmDiscard = false
    @State private var submitting = false
    @State private var failure: String?

    private var selected: DraftRecoveryItem? {
        store.pendingCrashDrafts.first { $0.id == selection } ?? store.pendingCrashDrafts.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Recover unsaved work").font(.title2.bold())
            if let item = selected {
                Picker("Draft", selection: Binding(get: { item.id }, set: { selection = $0 })) {
                    ForEach(Array(store.pendingCrashDrafts.enumerated()), id: \.element.id) { index, draft in
                        Text(draftTitle(draft, position: index + 1)).tag(draft.id)
                    }
                }
                .disabled(submitting || store.isBusy)

                if item.isVault {
                    Text("Enter the original vault password and any required unlock code. After restoring, use Save Encrypted Copy and Lock to write the changes to a new vault.")
                    SecureField("Original vault password", text: $password)
                        .disabled(submitting || store.isBusy)
                    SecureField("Unlock code, if required", text: $code)
                        .disabled(submitting || store.isBusy)
                    if store.hasLockedDraft {
                        Text("Unlock and save the current vault’s pending changes before restoring this draft.")
                    } else if !store.isLocked {
                        Text("Lock the current vault before restoring this draft.")
                    }
                } else {
                    Text("Your recovered documents will open as unsaved copies. Choose where to save each one.")
                }

                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").textSelection(.enabled)
                }
                HStack {
                    Button("Discard Draft…", role: .destructive) { confirmDiscard = true }
                    Spacer()
                    Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(item.isVault ? "Restore Vault Changes" : "Restore Files") { restore(item) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(item.isVault && (password.isEmpty || !store.isLocked || store.hasLockedDraft))
                }
                .disabled(submitting || store.isBusy)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24)
        .frame(width: 490)
        .onChange(of: selected?.id) { _, _ in clearInput() }
        .onDisappear { clearInput() }
        .alert("Discard this recovery draft?", isPresented: $confirmDiscard, presenting: selected) { item in
            Button("Cancel", role: .cancel) {}
            Button("Discard Draft", role: .destructive) {
                clearInput()
                submitting = true
                Task {
                    await store.discardCrashDraft(item)
                    operationFinished(for: item)
                }
            }
        } message: { _ in
            Text("The unsaved changes in this draft will be permanently removed.")
        }
    }

    private func draftTitle(_ item: DraftRecoveryItem, position: Int) -> String {
        let kind = item.isVault ? "Encrypted vault" : "Ordinary files"
        let modified = try? item.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let modified { return "\(position). \(kind) · \(modified.formatted(date: .abbreviated, time: .shortened))" }
        return "\(position). \(kind)"
    }

    private func clearInput() {
        password = ""
        code = ""
        failure = nil
    }

    private func restore(_ item: DraftRecoveryItem) {
        let enteredPassword = password
        let enteredCode = code
        clearInput()
        submitting = true
        Task {
            await store.restoreCrashDraft(item, password: enteredPassword, code: enteredCode)
            operationFinished(for: item)
        }
    }

    private func operationFinished(for item: DraftRecoveryItem) {
        submitting = false
        if store.pendingCrashDrafts.contains(item) { failure = store.statusMessage }
    }
}
