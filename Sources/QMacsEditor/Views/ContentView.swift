import SwiftUI

struct ContentView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
        } detail: {
            DetailView(store: store)
                .inspector(isPresented: $store.showInspector) {
                    InspectorView(store: store)
                        .inspectorColumnWidth(min: 280, ideal: 340, max: 420)
                }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                DraftRecoveryPanel(store: store)
                HStack {
                    if store.isBusy { ProgressView().controlSize(.small) }
                    Text(store.isBusy ? store.operationDescription : store.statusMessage)
                        .font(.caption).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    if store.offersVaultRecoveryCopy && !store.isLocked {
                        Button("Save Encrypted Copy and Lock…") { store.chooseEncryptedCopyDestination() }
                            .disabled(store.isBusy)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 7)
            }
            .background(.bar)
        }
        .searchable(text: $store.searchText, placement: .sidebar)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    store.createBuffer()
                } label: { Label("New Markdown File", systemImage: "doc.badge.plus") }
                .help("New Markdown File")

                Button { store.openTextFiles() } label: { Label("Open Files", systemImage: "folder") }
                .help("Open Files")

                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")

                Button {
                    store.showInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Inspector")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.toggleLock()
                } label: {
                    Label(store.isLocked ? "Unlock Vault" : "Lock Vault", systemImage: store.isLocked ? "lock.open" : "lock")
                }
                .help(store.isLocked ? "Unlock Vault" : "Lock Vault")
                .disabled(store.isLocked && store.isBusy)
            }
        }
        .onChange(of: store.selectedBufferID) { _, _ in store.rqmodValidation = .empty }
    }
}
