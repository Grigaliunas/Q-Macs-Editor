import SwiftUI
import UniformTypeIdentifiers

struct MobileTextDocument: FileDocument {
    static let readableContentTypes = [UTType.plainText]
    static let bom = Data([0xef, 0xbb, 0xbf])
    var text = ""
    var hasBOM = false

    init() {}
    init(bytes: Data) throws {
        hasBOM = bytes.starts(with: Self.bom)
        let bytes = hasBOM ? bytes.dropFirst(Self.bom.count) : bytes[...]
        guard !bytes.contains(0), let decoded = String(data: bytes, encoding: .utf8) else {
            throw TextFileIssue.invalidText
        }
        text = decoded
    }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw TextFileIssue.invalidText }
        try self.init(bytes: bytes)
    }
    var bytes: Data { (hasBOM ? Self.bom : Data()) + Data(text.utf8) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

enum TextFileIssue: LocalizedError {
    case invalidText, conflict

    var errorDescription: String? {
        switch self {
        case .invalidText: "Choose a UTF-8 text file."
        case .conflict: "The file changed in another app. Save a copy to keep your edits."
        }
    }
}

actor TextFileStorage {
    func open(_ url: URL) throws -> Data {
        guard url.pathExtension.lowercased() != "qmacs" else { throw TextFileIssue.invalidText }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Data, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    func save(_ bytes: Data, to url: URL, replacing original: Data) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Void, Error>?
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { url in
            result = Result {
                guard try Data(contentsOf: url) == original else { throw TextFileIssue.conflict }
                try bytes.write(to: url, options: .atomic)
            }
        }
        if let error { throw error }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
    }
}

struct MobileTextFileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var document = MobileTextDocument()
    @State private var url: URL?
    @State private var original = Data()
    @State private var dirty = false
    @State private var pendingSave: MobileTextDocument?
    @State private var choosing = false
    @State private var exporting = false
    @State private var confirmClose = false
    @State private var busy = false
    @State private var feedback: String?
    @State private var storage = TextFileStorage()

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                TextEditor(text: Binding(get: { document.text }, set: {
                    document.text = $0
                    dirty = true
                    feedback = nil
                }))
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .accessibilityLabel("File text").padding(.horizontal, 12)
                Divider()
                HStack {
                    if busy { ProgressView().controlSize(.small) }
                    Text(feedback ?? (dirty ? "Unsaved edits" : url == nil ? "UTF-8 text file" : "Saved"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save") { save() }.disabled(!dirty)
                }.padding(.horizontal).padding(.vertical, 10)
            }
            .disabled(busy)
            .navigationTitle(url?.lastPathComponent ?? "Untitled.txt").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { if dirty { confirmClose = true } else { dismiss() } }.disabled(busy)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Open Text File…", systemImage: "folder") { choosing = true }.disabled(dirty)
                        Button("Save a Copy…", systemImage: "square.and.arrow.up") { export() }
                    } label: { Label("File Actions", systemImage: "ellipsis.circle") }
                    .disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(dirty || busy)
        .confirmationDialog("Close without saving your edits?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Discard Edits", role: .destructive) { dismiss() }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.text]) { result in
            handle(result) { selected in
                let data = try await storage.open(selected)
                document = try MobileTextDocument(bytes: data)
                original = data
                url = selected
                dirty = false
                feedback = nil
            }
        }
        .fileExporter(isPresented: $exporting, document: pendingSave, contentType: .plainText,
                      defaultFilename: url?.lastPathComponent ?? "Untitled.txt") { result in
            let snapshot = pendingSave
            pendingSave = nil
            handle(result) { selected in
                guard let snapshot else { return }
                original = snapshot.bytes
                url = selected
                dirty = document.bytes != original
                feedback = dirty ? "Earlier edits saved" : "Saved"
            }
        }
        .overlay {
            if scenePhase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea()
            }
        }
    }

    private func export() {
        pendingSave = document
        exporting = true
    }

    private func save() {
        guard let url else { export(); return }
        handle(.success(url)) { destination in
            let bytes = document.bytes
            try await storage.save(bytes, to: destination, replacing: original)
            original = bytes
            dirty = false
            feedback = "Saved"
        }
    }

    private func handle(_ result: Result<URL, Error>, operation: @escaping @MainActor (URL) async throws -> Void) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await operation(result.get()) }
            catch let problem as NSError where problem.domain == NSCocoaErrorDomain && problem.code == NSUserCancelledError {}
            catch { feedback = error.localizedDescription }
        }
    }
}
