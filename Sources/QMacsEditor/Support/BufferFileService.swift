import AppKit
import Foundation

enum BufferFileService {
    struct SaveSelection {
        var url: URL
        var kind: BufferKind
        var fileExtension: String
    }

    private struct SaveFormat {
        var title: String
        var fileExtension: String
        var kind: BufferKind

        var menuTitle: String {
            "\(title) .\(fileExtension)"
        }
    }

    @MainActor
    static func chooseTextFiles() -> [URL] {
        prepareForPanel()
        let panel = NSOpenPanel()
        panel.title = "Open"
        panel.message = "Choose a file to open for editing."
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.treatsFilePackagesAsDirectories = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor
    static func chooseSaveURL(
        suggestedName: String,
        kind: BufferKind,
        directoryURL: URL? = nil,
        title: String = "Save Buffer",
        message: String = "Choose where to write the selected buffer as a local text file.",
        prompt: String = "Save"
    ) -> SaveSelection? {
        prepareForPanel()
        let panel = NSSavePanel()
        panel.title = title
        panel.message = message
        panel.prompt = prompt
        panel.canCreateDirectories = true
        panel.canSelectHiddenExtension = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = nameWithoutExtension(suggestedName)
        panel.directoryURL = directoryURL

        let defaultFormat = saveFormat(for: URL(fileURLWithPath: suggestedName).pathExtension, fallbackKind: kind)
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for format in saveFormats {
            popup.addItem(withTitle: format.menuTitle)
            popup.lastItem?.representedObject = format.fileExtension
        }
        popup.selectItem(withTitle: defaultFormat.menuTitle)

        let label = NSTextField(labelWithString: "File Format:")
        let accessory = NSStackView(views: [label, popup])
        accessory.orientation = .horizontal
        accessory.spacing = 8
        accessory.alignment = .centerY
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }
        let selectedExtension = popup.selectedItem?.representedObject as? String ?? defaultFormat.fileExtension
        let typedExtension = url.pathExtension.lowercased()
        let finalExtension = typedExtension.isEmpty ? selectedExtension : typedExtension
        let finalURL = typedExtension.isEmpty ? url.appendingPathExtension(finalExtension) : url
        return SaveSelection(
            url: finalURL,
            kind: BufferKind.inferred(fromFileExtension: finalExtension),
            fileExtension: finalExtension
        )
    }

    static func readBuffer(from url: URL) throws -> EditorBuffer {
        let data = try Data(contentsOf: url)
        guard let body = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadInapplicableStringEncodingError,
                userInfo: [NSFilePathErrorKey: url.path]
            )
        }

        let fileExtension = url.pathExtension.lowercased()
        let kind = BufferKind.inferred(fromFileExtension: fileExtension)
        return EditorBuffer(
            title: url.lastPathComponent,
            body: body,
            kind: kind,
            location: .file,
            tags: tags(for: fileExtension),
            sourcePath: url.path
        )
    }

    static func write(_ buffer: EditorBuffer, to url: URL) throws {
        try buffer.body.write(to: url, atomically: true, encoding: .utf8)
    }

    static func urlWithRequiredExtension(_ url: URL, fileExtension: String) -> URL {
        guard url.pathExtension.lowercased() != fileExtension.lowercased() else {
            return url
        }
        if url.pathExtension.isEmpty {
            return url.appendingPathExtension(fileExtension)
        }
        return url
            .deletingPathExtension()
            .appendingPathExtension(fileExtension)
    }

    private static func nameWithoutExtension(_ name: String) -> String {
        let url = URL(fileURLWithPath: name)
        guard !url.pathExtension.isEmpty else {
            return name
        }
        return url.deletingPathExtension().lastPathComponent
    }

    private static func saveFormat(for fileExtension: String, fallbackKind: BufferKind) -> SaveFormat {
        if let format = saveFormats.first(where: { $0.fileExtension == fileExtension.lowercased() }) {
            return format
        }
        return saveFormats.first { $0.fileExtension == fallbackKind.preferredFileExtension } ?? saveFormats[0]
    }

    @MainActor
    private static func prepareForPanel() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private static func tags(for fileExtension: String) -> [String] {
        var tags = ["file", BufferKind.inferred(fromFileExtension: fileExtension).rawValue]
        if !fileExtension.isEmpty {
            tags.append(fileExtension)
        }
        return tags
    }

    private static let saveFormats: [SaveFormat] = [
        SaveFormat(title: "Q-Macs Note", fileExtension: "qnote", kind: .note),
        SaveFormat(title: "Markdown", fileExtension: "md", kind: .note),
        SaveFormat(title: "Plain Text", fileExtension: "txt", kind: .note),
        SaveFormat(title: "Q-Macs Dashboard", fileExtension: "qdashboard", kind: .dashboard),
        SaveFormat(title: "Q-Macs Lisp", fileExtension: "qlisp", kind: .lisp),
        SaveFormat(title: "Common Lisp", fileExtension: "lisp", kind: .lisp),
        SaveFormat(title: "Emacs Lisp", fileExtension: "el", kind: .lisp),
        SaveFormat(title: "Scheme", fileExtension: "scm", kind: .lisp),
        SaveFormat(title: "RQmod", fileExtension: "rqmod", kind: .rqmod),
        SaveFormat(title: "Q-Macs Terminal", fileExtension: "qterminal", kind: .terminal),
        SaveFormat(title: "Shell Script", fileExtension: "sh", kind: .terminal),
        SaveFormat(title: "Log", fileExtension: "log", kind: .terminal),
        SaveFormat(title: "JSON", fileExtension: "json", kind: .note),
        SaveFormat(title: "YAML", fileExtension: "yaml", kind: .note),
        SaveFormat(title: "TOML", fileExtension: "toml", kind: .note),
        SaveFormat(title: "Swift", fileExtension: "swift", kind: .note),
        SaveFormat(title: "Rust", fileExtension: "rs", kind: .note),
        SaveFormat(title: "JavaScript", fileExtension: "js", kind: .note),
        SaveFormat(title: "TypeScript", fileExtension: "ts", kind: .note),
        SaveFormat(title: "Python", fileExtension: "py", kind: .note),
        SaveFormat(title: "SQL", fileExtension: "sql", kind: .note),
        SaveFormat(title: "HTML", fileExtension: "html", kind: .note),
        SaveFormat(title: "CSS", fileExtension: "css", kind: .note)
    ]
}
