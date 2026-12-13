import SwiftUI

struct SidebarView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        List(selection: $store.selectedBufferID) {
            Section("Files") {
                ForEach(store.filteredFileBuffers) { buffer in
                    BufferRow(buffer: buffer, isDirty: store.isBufferDirty(buffer))
                        .tag(buffer.id)
                        .contextMenu { bufferMenu(for: buffer) }
                }
            }

            Section("Vault") {
                VaultStatusRow(
                    title: store.vaultStatusTitle,
                    detail: store.vaultStatusDetail,
                    isLocked: store.isLocked
                )
                .tag(WorkspaceStore.lockedVaultSelectionID)

                if !store.isLocked {
                    ForEach(store.filteredVaultBuffers) { buffer in
                        BufferRow(buffer: buffer, isDirty: store.isBufferDirty(buffer))
                            .tag(buffer.id)
                            .contextMenu { bufferMenu(for: buffer) }
                    }

                    if !store.closedVaultBufferIDs.isEmpty {
                        Button("Show All Vault Documents") { store.showAllVaultBuffers() }
                    }
                    Button {
                        store.createVaultBuffer()
                    } label: {
                        Label("New Vault Note", systemImage: "doc.badge.plus")
                    }
                    .disabled(store.isBusy)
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

        Button("Close Document") {
            store.selectedBufferID = buffer.id
            store.closeSelectedBuffer()
        }

        if buffer.location == .vault {
            Button("Delete from Vault…", role: .destructive) {
                store.selectedBufferID = buffer.id
                store.deleteSelectedVaultBuffer()
            }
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
    let isDirty: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: buffer.kind.systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(buffer.title)
                    if isDirty { Image(systemName: "circle.fill").font(.system(size: 6)).accessibilityLabel("Unsaved changes") }
                }
                    .lineLimit(1)

                Text(rowDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var rowDetail: String {
        let fileExtension = URL(fileURLWithPath: buffer.sourcePath ?? buffer.title).pathExtension
        let suffix = buffer.location == .vault ? "vault.qmacs" : (fileExtension.isEmpty ? buffer.kind.fileExtensionLabel : "." + fileExtension)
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
