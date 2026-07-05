import SwiftUI

struct SidebarView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        List(selection: $store.selectedBufferID) {
            Section("Files") {
                ForEach(store.filteredFileBuffers) { buffer in
                    BufferRow(buffer: buffer)
                        .tag(buffer.id)
                        .contextMenu { bufferMenu(for: buffer) }
                }
            }

            Section("Vault") {
                if store.isLocked {
                    VaultStatusRow(
                        title: store.vaultStatusTitle,
                        detail: store.vaultStatusDetail,
                        isLocked: true
                    )
                    .tag(WorkspaceStore.lockedVaultSelectionID)
                } else {
                    ForEach(store.filteredVaultBuffers) { buffer in
                        BufferRow(buffer: buffer)
                            .tag(buffer.id)
                            .contextMenu { bufferMenu(for: buffer) }
                    }

                    if store.filteredVaultBuffers.isEmpty {
                        Text("No vault buffers")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 220, ideal: 260)
    }

    @ViewBuilder
    private func bufferMenu(for buffer: EditorBuffer) -> some View {
        Button("Save") {
            store.selectedBufferID = buffer.id
            store.saveSelectedBuffer()
        }

        Button("Save As...") {
            store.selectedBufferID = buffer.id
            store.saveSelectedBufferAs()
        }
        .disabled(buffer.location != .file)

        Button("Rename / Move File...") {
            store.selectedBufferID = buffer.id
            store.renameOrMoveSelectedFile()
        }
        .disabled(buffer.location != .file)

        Divider()

        Button("Duplicate") {
            store.selectedBufferID = buffer.id
            store.duplicateSelectedBuffer()
        }

        Button("Close Buffer", role: .destructive) {
            store.selectedBufferID = buffer.id
            store.deleteSelectedBuffer()
        }

        if buffer.location == .file, buffer.sourcePath != nil {
            Button("Move File to Trash", role: .destructive) {
                store.selectedBufferID = buffer.id
                store.moveSelectedFileToTrash()
            }
        }
    }
}

private struct BufferRow: View {
    let buffer: EditorBuffer

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: buffer.kind.systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(buffer.title)
                    .lineLimit(1)

                Text(rowDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var rowDetail: String {
        let suffix = buffer.location == .vault ? "vault.qmacs" : buffer.kind.fileExtensionLabel
        let tags = buffer.tags.joined(separator: " ")
        return tags.isEmpty ? suffix : "\(tags) - \(suffix)"
    }
}

private struct VaultStatusRow: View {
    let title: String
    let detail: String
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isLocked ? "lock.fill" : "lock.open")
                .foregroundStyle(isLocked ? Color.secondary : Color.green)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
