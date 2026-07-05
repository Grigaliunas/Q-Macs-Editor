import SwiftUI

struct EmptySelectionView: View {
    let store: WorkspaceStore

    var body: some View {
        ContentUnavailableView {
            Label("No Buffer", systemImage: "doc.text.magnifyingglass")
        } actions: {
            Button {
                store.createBuffer()
            } label: {
                Label("New Buffer", systemImage: "plus")
            }
        }
    }
}
