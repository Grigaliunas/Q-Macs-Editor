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
        .searchable(text: $store.searchText, placement: .sidebar)
        .toolbar {
            ToolbarItemGroup {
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
            }
        }
    }
}
