import Darwin
import Foundation

/// A recovered ordinary document has no write access or path back to the original.
struct LocalDraftRecord: Codable {
    let id: String
    let title: String
    let body: String
    let kind: BufferKind
    let encoding: String
    let byteOrderMark: Bool

    init?(_ document: EditorBuffer) {
        guard document.location == .file else { return nil }
        id = document.id
        title = document.title
        body = document.body
        kind = document.kind
        encoding = document.fileEncoding.rawValue
        byteOrderMark = document.hasByteOrderMark
    }

    var recoveredDocument: EditorBuffer {
        EditorBuffer(id: id, title: title, body: body, kind: kind, location: .file,
                     tags: kind.defaultTags, fileEncoding: BufferTextEncoding(rawValue: encoding) ?? .utf8,
                     hasByteOrderMark: byteOrderMark)
    }
}

struct DraftRecoveryItem: Identifiable, Equatable {
    let url: URL
    let isVault: Bool
    var id: URL { url }
}

private struct LocalDraftFile: Codable {
    static let maximumBytes = 256 * 1024 * 1024
    var version = 1
    let documents: [LocalDraftRecord]
}

/// Hold an exclusive directory descriptor for the whole session, including use of abandoned drafts.
private final class DraftLease {
    let directory: URL
    let descriptor: Int32

    init(directory: URL) throws {
        self.directory = directory
        descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    deinit {
        // rmdir succeeds only when all checkpoints were deliberately removed.
        _ = Darwin.rmdir(directory.path)
        Darwin.close(descriptor)
    }
}

final class DraftJournal {
    static let defaultRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("org.qgpl.qmacs.editor/Drafts", isDirectory: true)
    private let current: DraftLease
    private let abandoned: [DraftLease]
    let pending: [DraftRecoveryItem]
    var root: URL { current.directory.deletingLastPathComponent() }
    var filesURL: URL { current.directory.appendingPathComponent("files.json") }
    var vaultURL: URL { current.directory.appendingPathComponent(VaultIO.recoveryDraftFilename) }

    init(root: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The root lock makes creating and leasing a session indivisible to other launches.
        let rootFD = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_EXLOCK | O_CLOEXEC)
        guard rootFD >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(rootFD) }
        let siblings = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        current = try DraftLease(directory: directory)
        var leases = [DraftLease]()
        var items = [DraftRecoveryItem]()
        for sibling in siblings {
            let lease: DraftLease
            do { lease = try DraftLease(directory: sibling) }
            catch let error as POSIXError where error.code == .EWOULDBLOCK || error.code == .EAGAIN { continue }
            catch let error as POSIXError where error.code == .ENOENT || error.code == .ELOOP || error.code == .ENOTDIR { continue }
            // A terminated writer may leave an incomplete staging file beside the last committed checkpoint.
            for name in try fm.contentsOfDirectory(atPath: sibling.path)
                where name.hasPrefix(".qmacs-") && name.hasSuffix(".tmp")
                    && UUID(uuidString: String(name.dropFirst(7).dropLast(4))) != nil {
                try Self.remove(sibling.appendingPathComponent(name))
            }
            let count = items.count
            for (name, vault) in [("files.json", false), (VaultIO.recoveryDraftFilename, true)] {
                let url = sibling.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) { items.append(DraftRecoveryItem(url: url, isVault: vault)) }
            }
            if items.count > count { leases.append(lease) }
        }
        abandoned = leases
        pending = items
    }

    static func remove(_ url: URL) throws {
        if Darwin.unlink(url.path) != 0 && errno != ENOENT { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

extension VaultIO {
    func writeLocalDrafts(_ documents: [LocalDraftRecord], to url: URL) throws {
        guard !documents.isEmpty else { try DraftJournal.remove(url); return }
        let data = try JSONEncoder().encode(LocalDraftFile(documents: documents))
        guard data.count <= LocalDraftFile.maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        try PrivateFileStorage.replace(data, at: url)
    }

    func readLocalDrafts(at url: URL) throws -> [LocalDraftRecord] {
        let data = try PrivateFileStorage.read(at: url, maxBytes: LocalDraftFile.maximumBytes)
        let file = try JSONDecoder().decode(LocalDraftFile.self, from: data)
        guard file.version == 1, file.documents.allSatisfy({ !$0.id.isEmpty }),
              Set(file.documents.map(\.id)).count == file.documents.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return file.documents
    }
}
