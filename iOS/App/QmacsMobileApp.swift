import SwiftUI
import UniformTypeIdentifiers

@main
struct QmacsMobileApp: App {
    @State private var workspace = makeMobileWorkspace()
    var body: some Scene {
        WindowGroup { MobileEditorHome(workspace: workspace) }
    }
}

struct EncryptedVaultDocument: FileDocument {
    static let readableContentTypes = [UTType.data]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct MobileEditorHome: View {
    let workspace: MobileWorkspace
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedID: String?
    @State private var column = NavigationSplitViewColumn.sidebar
    @State private var settings = false
    @State private var textFiles = false
    @State private var exportDocument: EncryptedVaultDocument?
    @State private var showExporter = false
    @State private var confirmDiscard = false
    @State private var exportError: String?
    @State private var exporting = false
    @State private var credentialsID = UUID()

    var body: some View {
        Group {
            if workspace.phase == .open && !workspace.obscured {
                NavigationSplitView(preferredCompactColumn: $column) {
                    MobileNoteList(workspace: workspace, selection: $selectedID,
                                   settings: { settings = true }, openFiles: { textFiles = true }, add: addNote)
                } detail: {
                    if let id = selectedID, workspace.notes.contains(where: { $0.id == id }) {
                        MobileNoteEditor(workspace: workspace, id: id,
                                         export: exportCopy, discard: { confirmDiscard = true })
                    } else {
                        ContentUnavailableView {
                            Label("Your notes", systemImage: "square.and.pencil")
                        } description: {
                            Text("Select a note or start writing.")
                        } actions: { Button("New Note", action: addNote).buttonStyle(.borderedProminent) }
                    }
                }
            } else {
                NavigationStack {
                    VaultEntryScreen(workspace: workspace, settings: { settings = true },
                                     openFiles: { textFiles = true }, export: exportCopy, discard: { confirmDiscard = true })
                        .id(credentialsID)
                }
            }
        }
        .tint(Color.accentColor)
        .sheet(isPresented: $settings) { MobileSyncSettings(workspace: workspace) }
        .sheet(isPresented: $textFiles) { MobileTextFileEditor() }
        .fileExporter(isPresented: $showExporter, document: exportDocument,
                      contentType: .data, defaultFilename: "vault-recovery.qmacs") { result in
            exportDocument = nil
            if case .failure(let error) = result { exportError = error.localizedDescription }
        }
        .alert("Couldn’t export the vault", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
        .confirmationDialog("Discard local edits and reload?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard Local Edits", role: .destructive) { Task { await workspace.discardAndReload() } }
        } message: { Text("The encrypted recovery copy on this device will be removed. Export a copy first to keep your work.") }
        .task { await workspace.start() }
        .onChange(of: workspace.phase) { _, phase in
            if phase != .open { selectedID = nil; column = .sidebar }
        }
        .onChange(of: selectedID) { _, id in if id != nil { column = .detail } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                credentialsID = UUID()
                settings = false
                Task { await workspace.background() }
            } else if phase == .active { workspace.foreground() }
        }
        .overlay {
            if scenePhase != .active {
                ZStack {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                    Label("Qmacs Editor", systemImage: "lock.doc.fill")
                        .font(.title2.weight(.semibold))
                }.accessibilityHidden(true)
            }
        }
        .privacySensitive()
    }

    private func addNote() {
        if let id = workspace.addNote() { selectedID = id; column = .detail }
    }

    private func exportCopy() {
        guard !exporting else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do { exportDocument = try await EncryptedVaultDocument(workspace.exportBytes()); showExporter = true }
            catch { exportError = error.localizedDescription }
        }
    }
}

private struct VaultEntryScreen: View {
    let workspace: MobileWorkspace
    let settings: () -> Void
    let openFiles: () -> Void
    let export: () -> Void
    let discard: () -> Void
    @State private var password = ""
    @State private var confirmation = ""
    @State private var imageSizeMiB = VaultMetadata.defaultImageSizeMiB
    @State private var code = ""
    @State private var mismatch = false
    @FocusState private var focus: Field?
    private enum Field { case password, confirmation, code }

    private var creating: Bool { workspace.phase == .empty }
    private var needsCredentials: Bool { workspace.phase == .locked || workspace.obscured || creating }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: "lock.doc.fill")
                    .font(.system(size: 38, weight: .medium)).foregroundStyle(.tint)
                    .padding(16).background(.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 8) {
                    Text(heading).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Label(workspace.provider.title, systemImage: workspace.provider.symbol)
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                if workspace.phase == .loading {
                    ProgressView("Opening vault location…")
                } else {
                    if let message = workspace.message { Text(message).foregroundStyle(.secondary) }
                    if let failure = workspace.failure { Text(failure).foregroundStyle(.primary).accessibilityLabel("Vault status: \(failure)") }
                    if needsCredentials {
                        credentialFields
                        Button {
                            unlock()
                        } label: {
                            HStack {
                                if workspace.busy { ProgressView() }
                                Text(creating ? "Create Vault" : "Unlock Vault").fontWeight(.semibold)
                            }.frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(workspace.busy || password.isEmpty || (workspace.codePrompt != nil && code.isEmpty))
                        if creating && workspace.copyCandidate != nil {
                            Button("Copy Previous Vault Here") { Task { await workspace.usePreviousVault() } }
                                .disabled(workspace.busy)
                        }
                    } else {
                        Button("Choose Storage Location", action: settings)
                            .buttonStyle(.borderedProminent).controlSize(.large).disabled(!workspace.canChangeLocation)
                        Button("Try Again") { Task { await workspace.retry() } }.disabled(workspace.busy)
                    }
                    if workspace.recovery != nil && !workspace.obscured {
                        Divider()
                        Button("Export Encrypted Recovery Copy", action: export)
                        Button("Discard Local Edits…", role: .destructive, action: discard)
                    }
                }
            }
            .padding(26).frame(maxWidth: 480, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Qmacs Editor").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Text Files", systemImage: "doc.text", action: openFiles)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Sync Settings", systemImage: "externaldrive.connected.to.line.below", action: settings)
                    .disabled(!workspace.canChangeLocation)
            }
        }
        .onChange(of: workspace.codePrompt) { _, value in if value != nil { focus = .code } }
        .onChange(of: workspace.provider) { _, _ in password = ""; confirmation = ""; code = ""; mismatch = false }
        .onChange(of: workspace.selectedLocation) { _, _ in password = ""; confirmation = ""; code = ""; mismatch = false }
    }

    private var heading: String {
        switch workspace.phase {
        case .unavailable: return "Storage unavailable"
        case .empty: return "Create your vault"
        case .locked, .open: return "Unlock your vault"
        case .loading: return "Your vault"
        }
    }

    @ViewBuilder private var credentialFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            if creating {
                LabeledContent("Vault image size") {
                    Picker("Vault image size", selection: $imageSizeMiB) {
                        ForEach(VaultMetadata.imageSizesMiB, id: \.self) { size in
                            Text("\(size) MiB").tag(size)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("vault-image-size")
                    .disabled(workspace.busy)
                }
                Text("The file size is fixed. Each save writes the full image. Encryption uses ML-KEM-1024 and XChaCha20-Poly1305.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            SecureField("Master password", text: $password)
                .textContentType(creating ? .newPassword : .password)
                .focused($focus, equals: .password)
                .onSubmit { if creating { focus = .confirmation } else { unlock() } }
            if creating {
                SecureField("Confirm master password", text: $confirmation).textContentType(.newPassword)
                    .focused($focus, equals: .confirmation).onSubmit(unlock)
                if !password.isEmpty {
                    let strength = PasswordStrength.evaluate(password)
                    Text(strength.summary).font(.footnote).foregroundStyle(.secondary)
                }
                if mismatch { Text("The passwords don’t match.").font(.footnote).foregroundStyle(.red) }
            }
            if let prompt = workspace.codePrompt {
                SecureField(prompt, text: $code).textContentType(.oneTimeCode)
                    .focused($focus, equals: .code).onSubmit(unlock)
            }
        }
        .textFieldStyle(.roundedBorder)
        .autocorrectionDisabled().textInputAutocapitalization(.never)
    }

    private func unlock() {
        guard !workspace.busy, !password.isEmpty else { return }
        mismatch = creating && confirmation != password
        guard !mismatch else { return }
        focus = nil
        let newImageSize = creating ? imageSizeMiB : nil
        Task {
            if let newImageSize { await workspace.createVault(password: password, imageSizeMiB: newImageSize) }
            else { await workspace.unlock(password: password, code: code) }
        }
    }
}

private struct MobileNoteList: View {
    let workspace: MobileWorkspace
    @Binding var selection: String?
    let settings: () -> Void
    let openFiles: () -> Void
    let add: () -> Void
    @State private var query = ""

    var body: some View {
        List(selection: $selection) {
            Section {
                Button("Text Files", systemImage: "doc.text", action: openFiles)
                Button(action: settings) {
                    Label(workspace.provider.title, systemImage: workspace.provider.symbol)
                        .font(.subheadline.weight(.medium))
                }.disabled(!workspace.canChangeLocation)
            } footer: {
                if let size = workspace.imageSizeMiB {
                    Text("\(size) MiB vault image · ML-KEM-1024")
                } else {
                    Text("Legacy vault · XChaCha20-Poly1305")
                }
            }
            Section("Notes") {
                ForEach(filtered) { note in
                    NavigationLink(value: note.id) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(note.title.isEmpty ? "Untitled" : note.title).font(.headline).lineLimit(1)
                            if !note.body.isEmpty {
                                Text(String(note.body.prefix(160))).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }.padding(.vertical, 3)
                    }
                }
                if filtered.isEmpty {
                    if query.isEmpty {
                        Button(action: add) { Label("Create a Note", systemImage: "plus") }
                    } else { Text("No matching notes").foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Vault")
        .searchable(text: $query, prompt: "Search notes")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Lock Vault", systemImage: "lock", action: { Task { await workspace.lock() } })
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("New Note", systemImage: "square.and.pencil", action: add)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if workspace.failure != nil || workspace.dirty || workspace.saving {
                VaultSyncStatus(workspace: workspace)
            }
        }
        .refreshable { await workspace.refresh() }
    }

    private var filtered: [EditorBuffer] {
        let sorted = workspace.notes.sorted { $0.updatedAt > $1.updatedAt }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.body.localizedCaseInsensitiveContains(query) }
    }
}

private struct VaultSyncStatus: View {
    let workspace: MobileWorkspace
    var body: some View {
        HStack(spacing: 8) {
            if workspace.saving { ProgressView().controlSize(.small) }
            else { Image(systemName: workspace.failure != nil ? "exclamationmark.triangle" : "checkmark.icloud") }
            Text(workspace.failure ?? (workspace.saving ? "Saving…" : workspace.dirty ? "Unsaved edits" : workspace.message ?? "Saved"))
                .font(.footnote)
            Spacer()
            if workspace.dirty && !workspace.saving {
                Button("Save") { Task { await workspace.save() } }.font(.subheadline.weight(.semibold))
            }
        }
        .padding(.horizontal).padding(.vertical, 10).background(.regularMaterial)
        .accessibilityElement(children: .contain)
    }
}

private struct MobileNoteEditor: View {
    let workspace: MobileWorkspace
    let id: String
    let export: () -> Void
    let discard: () -> Void

    private var note: EditorBuffer? { workspace.notes.first { $0.id == id } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Untitled", text: Binding(get: { note?.title ?? "" }, set: { workspace.edit(id, title: $0) }), axis: .vertical)
                .font(.title.bold()).accessibilityLabel("Note title").padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            TextEditor(text: Binding(get: { note?.body ?? "" }, set: { workspace.edit(id, body: $0) }))
                .font(.system(.body, design: .monospaced)).accessibilityLabel("Note text")
                .padding(.horizontal, 16).padding(.top, 5)
            VaultSyncStatus(workspace: workspace)
        }
        .navigationTitle("Editor").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Save Now", systemImage: "checkmark") { Task { await workspace.save() } }
                        .disabled(!workspace.dirty || workspace.saving)
                    Button("Check for Changes", systemImage: "arrow.clockwise") { Task { await workspace.refresh() } }
                        .disabled(workspace.dirty || workspace.saving)
                    Button("Export Encrypted Copy…", systemImage: "square.and.arrow.up", action: export)
                    if workspace.dirty {
                        Button("Discard Local Edits…", systemImage: "arrow.uturn.backward", role: .destructive, action: discard)
                    }
                    Button("Lock Vault", systemImage: "lock") { Task { await workspace.lock() } }
                } label: { Label("Note Actions", systemImage: "ellipsis.circle") }
            }
        }
    }
}
