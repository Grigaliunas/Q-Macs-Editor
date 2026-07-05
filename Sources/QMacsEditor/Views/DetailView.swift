import SwiftUI

struct DetailView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Group {
            if let buffer = store.selectedBuffer {
                EditorSurface(store: store, buffer: buffer)
            } else if store.isVaultPlaceholderSelected {
                LockView(store: store)
            } else {
                EmptySelectionView(store: store)
            }
        }
        .navigationTitle(store.selectedBuffer?.title ?? "Q-Macs Editor")
    }
}

private struct EditorSurface: View {
    @Bindable var store: WorkspaceStore
    let buffer: EditorBuffer

    var body: some View {
        let theme = store.selectedTheme
        VStack(spacing: 0) {
            EditorHeader(store: store, buffer: buffer)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .background(theme.backgroundColor.opacity(0.96))

            Divider()

            ZStack {
                theme.backgroundColor

                SyntaxTextView(text: bodyBinding, theme: theme, syntax: store.activeSyntaxProfile)
            }
        }
        .foregroundStyle(theme.foregroundColor)
        .background(theme.backgroundColor)
    }

    private var bodyBinding: Binding<String> {
        Binding {
            store.selectedBuffer?.body ?? ""
        } set: { value in
            store.updateSelectedBody(value)
        }
    }
}

private struct EditorHeader: View {
    @Bindable var store: WorkspaceStore
    let buffer: EditorBuffer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                TextField("Title", text: titleBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 26, weight: .semibold))

                Picker("Kind", selection: kindBinding) {
                    ForEach(BufferKind.allCases) { kind in
                        Label(kind.title, systemImage: kind.systemImage)
                            .tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 130)
            }

            HStack(spacing: 8) {
                StatusBadge(title: buffer.location == .vault ? "Vault" : "File", systemImage: buffer.location.systemImage)
                StatusBadge(title: store.cryptoManifest.symmetric, systemImage: "lock.shield")
                StatusBadge(title: store.cryptoManifest.kdf, systemImage: "key")
                StatusBadge(title: buffer.encryptedSnapshot == nil ? "No snapshot" : "Snapshot ready", systemImage: "externaldrive.badge.checkmark")
                StatusBadge(title: store.selectedTheme.name, systemImage: "paintpalette")
                StatusBadge(title: store.activeSyntaxProfile.title, systemImage: "textformat")
                StatusBadge(title: buffer.kind.fileExtensionLabel, systemImage: "doc.badge.gearshape")
            }

            HStack(spacing: 10) {
                Picker("Syntax", selection: syntaxBinding) {
                    ForEach(store.availableSyntaxes) { syntax in
                        Text(syntax.title)
                            .tag(syntax.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)

                SyntaxSampleLine(profile: store.activeSyntaxProfile, theme: store.selectedTheme)
            }
        }
    }

    private var titleBinding: Binding<String> {
        Binding {
            store.selectedBuffer?.title ?? ""
        } set: { value in
            store.updateSelectedTitle(value)
        }
    }

    private var kindBinding: Binding<BufferKind> {
        Binding {
            store.selectedBuffer?.kind ?? .note
        } set: { value in
            store.updateSelectedKind(value)
        }
    }

    private var syntaxBinding: Binding<String> {
        Binding {
            store.selectedSyntaxID
        } set: { value in
            store.selectSyntax(value)
        }
    }
}

private struct StatusBadge: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
