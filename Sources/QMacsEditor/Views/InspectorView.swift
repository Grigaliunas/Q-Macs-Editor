import SwiftUI

struct InspectorView: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                EditorToolsPanel(store: store)
                    .disabled(store.isBusy && store.selectedBuffer?.location == .vault)
                if store.showPreview {
                    EditorPreviewPanel(store: store)
                }
                ThemePanel(store: store)
                if store.selectedBuffer?.kind == .rqmod {
                    RqmodPanel(store: store)
                }
                BufferMetadataPanel(store: store)
                    .disabled(store.isBusy && store.selectedBuffer?.location == .vault)
            }
            .padding(16)
        }
    }
}

private struct EditorToolsPanel: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Panel(title: "Edit", systemImage: "text.cursor") {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    store.showPreview.toggle()
                } label: {
                    Label(store.showPreview ? "Hide Preview" : "Preview", systemImage: store.showPreview ? "eye.slash" : "eye")
                        .frame(maxWidth: .infinity)
                }
                .disabled(store.selectedBuffer == nil)

                HStack(spacing: 8) {
                    IconToolButton(title: "Undo", systemImage: "arrow.uturn.backward") {
                        EditorTextCommands.undo()
                    }

                    IconToolButton(title: "Redo", systemImage: "arrow.uturn.forward") {
                        EditorTextCommands.redo()
                    }

                    Divider()
                        .frame(height: 24)

                    IconToolButton(title: "Cut", systemImage: "scissors") {
                        EditorTextCommands.cut()
                    }

                    IconToolButton(title: "Copy", systemImage: "doc.on.doc") {
                        EditorTextCommands.copy()
                    }

                    IconToolButton(title: "Paste", systemImage: "clipboard") {
                        EditorTextCommands.paste()
                    }

                    IconToolButton(title: "Select All", systemImage: "text.badge.checkmark") {
                        EditorTextCommands.selectAll()
                    }
                }

                Divider()

                Text("Insert")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(EditorSnippet.allCases) { snippet in
                        Button {
                            store.insertEditorSnippet(snippet)
                        } label: {
                            Label(snippet.title, systemImage: snippet.systemImage)
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                        .disabled(store.selectedBuffer == nil)
                        .help("Insert \(snippet.title)")
                    }
                }

                Divider()

                ManifestRow(label: "Words", value: "\(store.selectedBufferWordCount)")
                ManifestRow(label: "Lines", value: "\(store.selectedBufferLineCount)")
                ManifestRow(label: "Chars", value: "\(store.selectedBufferCharacterCount)")
            }
        }
    }
}

private struct EditorPreviewPanel: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Panel(title: "Preview", systemImage: "eye") {
            if let buffer = store.selectedBuffer {
                VStack(alignment: .leading, spacing: 10) {
                    ManifestRow(label: "Mode", value: store.activeSyntaxProfile.title)

                    if store.activeSyntaxProfile.id == SyntaxProfile.markdown.id {
                        MarkdownPreview(text: buffer.body)
                    } else {
                        SyntaxTextView(
                            text: .constant(buffer.body),
                            theme: store.selectedTheme,
                            syntax: store.activeSyntaxProfile,
                            isEditable: false,
                            documentID: buffer.id,
                            isVaultDocument: buffer.location == .vault
                        )
                        .frame(minHeight: 240, idealHeight: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            } else {
                Text("No buffer")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct MarkdownPreview: View {
    let text: String

    var body: some View {
        let lines = text.components(separatedBy: .newlines)
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(lines.indices, id: \.self) { index in
                markdownLine(lines[index])
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder
    private func markdownLine(_ line: String) -> some View {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            Spacer()
                .frame(height: 4)
        } else if let heading = heading(in: line) {
            inlineText(heading.text)
                .font(.system(size: heading.size, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
            Label(trimmed.dropFirst(6).description, systemImage: "square")
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") || trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("* [X] ") {
            Label(trimmed.dropFirst(6).description, systemImage: "checkmark.square")
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•")
                inlineText(String(trimmed.dropFirst(2)))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if trimmed.hasPrefix("> ") {
            inlineText(String(trimmed.dropFirst(2)))
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(.secondary.opacity(0.35))
                        .frame(width: 3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if trimmed.hasPrefix("```") {
            Text(trimmed)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            inlineText(line)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func inlineText(_ value: String) -> Text {
        if let attributed = try? AttributedString(markdown: value) {
            return Text(attributed)
        }
        return Text(value)
    }

    private func heading(in line: String) -> (text: String, size: CGFloat)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let count = trimmed.prefix { $0 == "#" }.count
        guard count > 0, count <= 6, trimmed.dropFirst(count).first == " " else {
            return nil
        }
        let size = max(13, CGFloat(24 - (count * 2)))
        return (String(trimmed.dropFirst(count + 1)), size)
    }
}

private struct ThemePanel: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Panel(title: "Appearance", systemImage: "paintpalette") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Theme", selection: themeBinding) {
                    ForEach(store.availableThemes) { theme in
                        Text(theme.name)
                            .tag(theme.id)
                    }
                }
                .pickerStyle(.menu)

                ThemeSwatchStrip(theme: store.selectedTheme)
                ManifestRow(label: "Syntax", value: store.activeSyntaxProfile.title)
                SyntaxSampleLine(profile: store.activeSyntaxProfile, theme: store.selectedTheme)
            }
        }
    }

    private var themeBinding: Binding<String> {
        Binding {
            store.selectedThemeID
        } set: { value in
            store.selectTheme(value)
        }
    }
}

private struct RqmodPanel: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Panel(title: "RQmod", systemImage: "curlybraces") {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    store.validateSelectedRqmod()
                } label: {
                    Label("Validate", systemImage: "checkmark.seal")
                }
                .disabled(store.selectedBuffer == nil)

                ManifestRow(label: "Model", value: store.rqmodValidation.auditName ?? "Not detected")
                ManifestRow(label: "Status", value: store.rqmodValidation.valid ? "Valid" : "Needs review")
                ManifestRow(label: "Sections", value: store.rqmodValidation.sections.joined(separator: ", "))
                ManifestRow(label: "Outputs", value: store.rqmodValidation.artifacts.joined(separator: ", "))

                if !store.rqmodValidation.warnings.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(store.rqmodValidation.warnings, id: \.self) { warning in
                            Text(warning)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(8)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
    }
}

private struct BufferMetadataPanel: View {
    @Bindable var store: WorkspaceStore

    var body: some View {
        Panel(title: "Metadata", systemImage: "tag") {
            VStack(alignment: .leading, spacing: 10) {
                if let buffer = store.selectedBuffer {
                    if buffer.location == .vault {
                        TextField("Tags", text: tagBinding(for: buffer))
                            .textFieldStyle(.roundedBorder)
                    } else if buffer.sourcePath != nil {
                        ManifestRow(label: "File tags", value: buffer.tags.joined(separator: ", "))
                            .help("These tags are derived from the file type and extension.")
                    }

                    ManifestRow(label: "Updated", value: buffer.updatedAt.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("No buffer")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tagBinding(for buffer: EditorBuffer) -> Binding<String> {
        Binding {
            buffer.tags.joined(separator: ", ")
        } set: { value in
            let tags = value
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            store.updateSelectedTags(tags)
        }
    }
}

private struct Panel<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct IconToolButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.bordered)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct ManifestRow: View {
    let label: String
    let value: String

    var body: some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)

            Text(value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
    }
}
