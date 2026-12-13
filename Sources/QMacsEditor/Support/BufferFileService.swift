import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

enum BufferFileError: LocalizedError {
    case fileChangedOnDisk(String)
    case unsupportedEncoding(String)
    case invalidSaveDestination(String)

    var errorDescription: String? {
        switch self {
        case .fileChangedOnDisk(let path):
            "The file changed on disk: \(path). Reopen it or use Save As to preserve both versions."
        case .unsupportedEncoding(let path):
            "The file is not valid UTF-8 or BOM-marked Unicode text: \(path)."
        case .invalidSaveDestination(let message):
            message
        }
    }
}

enum BufferFileService {
    struct SaveSelection {
        var url: URL
        var kind: BufferKind
        var fileExtension: String
        var targetDiskSignature: String?
    }

    private struct SaveFormat {
        var title: String
        var fileExtension: String
        var kind: BufferKind

        var menuTitle: String {
            "\(title) .\(fileExtension)"
        }
    }

    // Normalize before NSSavePanel validates the destination or asks to replace it.
    @MainActor
    private final class SavePanelController: NSObject, NSOpenSavePanelDelegate {
        weak var panel: NSSavePanel?
        var fileExtension: String

        init(panel: NSSavePanel, fileExtension: String) {
            self.panel = panel
            self.fileExtension = fileExtension
        }

        func panel(_ sender: Any, userEnteredFilename filename: String, confirmed okFlag: Bool) -> String? {
            BufferFileService.urlWithRequiredExtension(URL(fileURLWithPath: filename), fileExtension: fileExtension)
                .lastPathComponent
        }

        func panel(_ sender: Any, validate url: URL) throws {
            let normalized = BufferFileService.urlWithRequiredExtension(url, fileExtension: fileExtension)
            guard normalized.lastPathComponent == url.lastPathComponent else {
                // Some panel implementations can ignore filename customization. Keep the panel
                // open so native replacement validation and the sandbox grant cover the final URL.
                panel?.nameFieldStringValue = normalized.lastPathComponent
                throw BufferFileError.invalidSaveDestination(
                    "The selected format requires .\(fileExtension). The file name has been changed to \(normalized.lastPathComponent). Review it and click Save again."
                )
            }
        }

        @objc func changeFormat(_ sender: NSPopUpButton) {
            guard let selected = sender.selectedItem?.representedObject as? String, let panel else { return }
            fileExtension = selected
            applyFormat()
            panel.nameFieldStringValue = BufferFileService.urlWithRequiredExtension(
                URL(fileURLWithPath: panel.nameFieldStringValue), fileExtension: selected
            ).lastPathComponent
        }

        func applyFormat() {
            panel?.allowedContentTypes = [UTType(filenameExtension: fileExtension) ?? .data]
            panel?.allowsOtherFileTypes = false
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
        panel.directoryURL = directoryURL

        let defaultFormat = saveFormat(for: URL(fileURLWithPath: suggestedName).pathExtension, fallbackKind: kind)
        panel.nameFieldStringValue = urlWithRequiredExtension(
            URL(fileURLWithPath: suggestedName), fileExtension: defaultFormat.fileExtension
        ).lastPathComponent
        let controller = SavePanelController(panel: panel, fileExtension: defaultFormat.fileExtension)
        panel.delegate = controller
        controller.applyFormat()
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        for format in saveFormats {
            popup.addItem(withTitle: format.menuTitle)
            popup.lastItem?.representedObject = format.fileExtension
        }
        popup.selectItem(withTitle: defaultFormat.menuTitle)
        popup.target = controller
        popup.action = #selector(SavePanelController.changeFormat(_:))

        let label = NSTextField(labelWithString: "File Format:")
        let accessory = NSStackView(views: [label, popup])
        accessory.orientation = .horizontal
        accessory.spacing = 8
        accessory.alignment = .centerY
        panel.accessoryView = accessory

        guard panel.runModal() == .OK else { return nil }
        guard let url = panel.url else {
            NSAlert(error: BufferFileError.invalidSaveDestination("The save dialog did not return a destination. Please try Save As again.")).runModal()
            return nil
        }
        // Never change panel.url after confirmation: its replace prompt must refer to this exact URL.
        let finalExtension = url.pathExtension.lowercased()
        guard finalExtension == controller.fileExtension else {
            NSAlert(error: BufferFileError.invalidSaveDestination("The save dialog did not confirm the selected .\(controller.fileExtension) format. Please try Save As again.")).runModal()
            return nil
        }
        return SaveSelection(
            url: url,
            kind: saveFormats.first(where: { $0.fileExtension == finalExtension })?.kind
                ?? BufferKind.inferred(fromFileExtension: finalExtension),
            fileExtension: finalExtension,
            targetDiskSignature: try? diskSignature(at: url)
        )
    }

    static func readBuffer(from url: URL) throws -> EditorBuffer {
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let decoded = try decodeText(data, path: url.path)

        let fileExtension = url.pathExtension.lowercased()
        let kind = BufferKind.inferred(fromFileExtension: fileExtension)
        return EditorBuffer(
            title: url.lastPathComponent,
            body: decoded.text,
            kind: kind,
            location: .file,
            tags: tags(for: fileExtension),
            sourcePath: canonicalFileIdentity(for: url),
            diskSignature: signature(of: data),
            fileEncoding: decoded.encoding,
            hasByteOrderMark: decoded.hasByteOrderMark,
            sourceBookmark: try? makeSecurityScopedBookmark(for: url)
        )
    }

    @discardableResult
    static func write(_ buffer: EditorBuffer, to url: URL, replacingDiskSignature: String? = nil) throws -> String {
        let scopedURL = buffer.sourceBookmark.flatMap { try? resolveSecurityScopedBookmark($0).url }
        let sourceScope = scopedURL?.startAccessingSecurityScopedResource() ?? false
        let targetScope = url.startAccessingSecurityScopedResource()
        defer {
            if sourceScope { scopedURL?.stopAccessingSecurityScopedResource() }
            if targetScope { url.stopAccessingSecurityScopedResource() }
        }

        let isOriginalFile = buffer.sourcePath.map {
            canonicalFileIdentity(for: URL(fileURLWithPath: $0)) == canonicalFileIdentity(for: url)
        } ?? false
        let expected = replacingDiskSignature ?? (isOriginalFile ? buffer.diskSignature : nil)
        let current = try diskSignature(at: url)
        guard current == expected else {
            throw BufferFileError.fileChangedOnDisk(url.path)
        }
        let data = try encodeText(buffer.body, encoding: buffer.fileEncoding, hasByteOrderMark: buffer.hasByteOrderMark)
        try data.write(to: url, options: .atomic)
        return signature(of: data)
    }

    static func canonicalFileIdentity(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    static func diskSignature(at url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return signature(of: try Data(contentsOf: url))
    }

    static func makeSecurityScopedBookmark(for url: URL, readOnly: Bool = false) throws -> Data {
        var options: URL.BookmarkCreationOptions = [.withSecurityScope]
        if readOnly { options.insert(.securityScopeAllowOnlyReadAccess) }
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolveSecurityScopedBookmark(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        return (url, isStale)
    }

    static func encodeText(_ text: String, encoding: BufferTextEncoding, hasByteOrderMark: Bool) throws -> Data {
        guard let encoded = text.data(using: encoding.foundationEncoding, allowLossyConversion: false) else {
            throw BufferFileError.unsupportedEncoding("buffer")
        }
        return hasByteOrderMark ? encoding.byteOrderMark + encoded : encoded
    }

    static func decodeText(_ data: Data, path: String = "buffer") throws -> (text: String, encoding: BufferTextEncoding, hasByteOrderMark: Bool) {
        // UTF-32 markers must be checked before their UTF-16 prefixes.
        let markedEncodings: [BufferTextEncoding] = [.utf32LittleEndian, .utf32BigEndian, .utf8, .utf16LittleEndian, .utf16BigEndian]
        for encoding in markedEncodings where data.starts(with: encoding.byteOrderMark) {
            let body = Data(data.dropFirst(encoding.byteOrderMark.count))
            let codeUnitBytes: Int
            switch encoding {
            case .utf8: codeUnitBytes = 1
            case .utf16LittleEndian, .utf16BigEndian: codeUnitBytes = 2
            case .utf32LittleEndian, .utf32BigEndian: codeUnitBytes = 4
            }
            // Foundation can accept truncated UTF-16 data; require complete code units and a lossless round trip.
            guard body.count % codeUnitBytes == 0,
                  let text = String(data: body, encoding: encoding.foundationEncoding),
                  text.data(using: encoding.foundationEncoding, allowLossyConversion: false) == body else {
                throw BufferFileError.unsupportedEncoding(path)
            }
            return (text, encoding, true)
        }
        // Unmarked non-UTF8 is ambiguous; refuse to silently turn a binary file into text.
        guard let text = String(data: data, encoding: .utf8), !data.contains(0) else {
            throw BufferFileError.unsupportedEncoding(path)
        }
        return (text, .utf8, false)
    }

    private static func signature(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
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

    private static func saveFormat(for fileExtension: String, fallbackKind: BufferKind) -> SaveFormat {
        if let format = saveFormats.first(where: { $0.fileExtension == fileExtension.lowercased() }) {
            return format
        }
        let preferredExtension = fallbackKind == .note ? "md" : fallbackKind.preferredFileExtension
        return saveFormats.first { $0.fileExtension == preferredExtension } ?? saveFormats[0]
    }

    @MainActor
    private static func prepareForPanel() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    static func tags(for fileExtension: String) -> [String] {
        var tags = ["file", BufferKind.inferred(fromFileExtension: fileExtension).rawValue]
        if !fileExtension.isEmpty {
            tags.append(fileExtension)
        }
        return tags
    }

    private static let saveFormats: [SaveFormat] = [
        SaveFormat(title: "Qmacs Note", fileExtension: "qnote", kind: .note),
        SaveFormat(title: "Markdown", fileExtension: "md", kind: .note),
        SaveFormat(title: "Plain Text", fileExtension: "txt", kind: .note),
        SaveFormat(title: "Qmacs Dashboard", fileExtension: "qdashboard", kind: .dashboard),
        SaveFormat(title: "Qmacs Lisp", fileExtension: "qlisp", kind: .lisp),
        SaveFormat(title: "Common Lisp", fileExtension: "lisp", kind: .lisp),
        SaveFormat(title: "Emacs Lisp", fileExtension: "el", kind: .lisp),
        SaveFormat(title: "Scheme", fileExtension: "scm", kind: .lisp),
        SaveFormat(title: "RQmod", fileExtension: "rqmod", kind: .rqmod),
        SaveFormat(title: "Qmacs Terminal", fileExtension: "qterminal", kind: .terminal),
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
