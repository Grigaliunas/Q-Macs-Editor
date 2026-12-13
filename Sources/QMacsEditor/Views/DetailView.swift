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
        .navigationTitle(store.selectedBuffer?.title ?? "Qmacs Editor")
    }
}

private struct EditorSurface: View {
    @Bindable var store: WorkspaceStore
    let buffer: EditorBuffer

    var body: some View {
        let theme = store.selectedTheme
        VStack(spacing: 0) {
            EditorHeader(store: store, buffer: buffer)
                .disabled(store.isBusy && buffer.location == .vault)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .background(theme.backgroundColor.opacity(0.96))

            Divider()

            ZStack {
                theme.backgroundColor

                SyntaxTextView(text: bodyBinding, theme: theme, syntax: store.activeSyntaxProfile, isEditable: !(store.isBusy && buffer.location == .vault), documentID: buffer.id, isVaultDocument: buffer.location == .vault)
                    .disabled(store.isBusy && buffer.location == .vault)
            }

            if buffer.kind == .lisp, let result = store.lispDocumentResult {
                Divider()
                switch result {
                case .output(let text):
                    resultPanel("Result", text: text.isEmpty ? "No output" : text)
                case .error(let message):
                    resultPanel("Evaluation error", text: message)
                }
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

    private func resultPanel(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ScrollView {
                Text(verbatim: text)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 100)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }
}

private struct EditorHeader: View {
    @Bindable var store: WorkspaceStore
    let buffer: EditorBuffer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if store.isBufferDirty(buffer) { Image(systemName: "circle.fill").font(.system(size: 8)).help("Unsaved changes") }
                if store.selectedBufferHasSourceFile {
                    Text(buffer.title)
                        .font(.system(size: 26, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Rename / Move…") { store.renameOrMoveSelectedFile() }
                } else {
                    TextField("Title", text: titleBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 26, weight: .semibold))
                }

                if buffer.location == .vault {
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
            }

            HStack(spacing: 8) {
                StatusBadge(title: buffer.location == .vault ? "Vault" : "File", systemImage: buffer.location.systemImage)
                if buffer.location == .vault {
                    StatusBadge(title: store.cryptoManifest.symmetric, systemImage: "lock.shield")
                    StatusBadge(title: store.cryptoManifest.kdf, systemImage: "key")
                    StatusBadge(title: buffer.encryptedSnapshot == nil ? "No snapshot" : "Snapshot ready", systemImage: "externaldrive.badge.checkmark")
                } else {
                    StatusBadge(title: buffer.fileEncoding.rawValue, systemImage: "doc.text")
                }
                StatusBadge(title: store.selectedTheme.name, systemImage: "paintpalette")
                StatusBadge(title: store.activeSyntaxProfile.title, systemImage: "textformat")
                StatusBadge(title: store.selectedBufferFileTypeSummary, systemImage: "doc.badge.gearshape")
            }

            HStack(spacing: 10) {
                Picker("Syntax", selection: syntaxBinding) {
                    ForEach(store.availableSyntaxes) { syntax in
                        Text(syntax.title)
                            .tag(syntax.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 170)

                if buffer.kind == .lisp {
                    Button {
                        store.runCurrentLispDocument()
                    } label: {
                        Label(store.isRunningLispDocument ? "Running…" : "Run", systemImage: "play.fill")
                    }
                    .disabled(!store.canRunCurrentLispDocument)
                    .help("Run Current Lisp Document (⌘↩)")
                }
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
