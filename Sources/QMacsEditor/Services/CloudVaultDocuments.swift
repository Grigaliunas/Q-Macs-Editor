import CryptoKit
import Foundation
import Network

enum CloudVaultAccessError: LocalizedError {
    case unavailable, inventoryUnavailable, changedAccount, conflict, downloading

    var errorDescription: String? {
        switch self {
        case .unavailable: return "iCloud Drive is unavailable. Sign in to iCloud and enable iCloud Drive, or choose another vault folder."
        case .inventoryUnavailable: return "The iCloud Drive document list is unavailable. Check your connection and try again."
        case .changedAccount: return "The iCloud account changed. Reopen the vault before continuing."
        case .conflict: return "iCloud has conflicting versions of this vault. Keep your edits and resolve the versions before saving."
        case .downloading: return "iCloud is downloading the latest vault. Try again when the download finishes."
        }
    }
}

/// The container, account identity and document discovery must agree across both platforms.
enum CloudVaultDocuments {
    static let containerIdentifier = "iCloud.org.qgpl.qmacs.editor"

    struct Folder: Equatable, Sendable {
        let directory: URL
        let identity: String
    }

    static func defaultCloudFolder() throws -> Folder {
        let manager = FileManager.default
        guard let account = manager.ubiquityIdentityToken,
              let container = manager.url(forUbiquityContainerIdentifier: containerIdentifier) else {
            throw CloudVaultAccessError.unavailable
        }
        let encoded = try NSKeyedArchiver.archivedData(withRootObject: account, requiringSecureCoding: false)
        let identity = Data(SHA256.hash(data: encoded)).base64EncodedString()
        return Folder(directory: container.appendingPathComponent("Documents", isDirectory: true), identity: identity)
    }

    /// Distinguish an empty directory from an evicted, stale or conflicted document.
    static func cachedVaultExists(at url: URL) throws -> Bool {
        guard !hasPlaceholder(at: url) else { throw CloudVaultAccessError.downloading }
        // The ubiquitous-item keys alone can return nil for a missing URL without an error.
        var item = url
        item.removeAllCachedResourceValues()
        let values: URLResourceValues
        do {
            values = try item.resourceValues(forKeys: [.isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
                .ubiquitousItemDownloadingErrorKey, .ubiquitousItemHasUnresolvedConflictsKey])
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return false
        }
        if values.ubiquitousItemHasUnresolvedConflicts == true ||
            !(NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).isEmpty {
            throw CloudVaultAccessError.conflict
        }
        if let error = values.ubiquitousItemDownloadingError { throw error }
        if values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus, status != .current {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw CloudVaultAccessError.downloading
        }
        return true
    }

    private static func hasPlaceholder(at url: URL) -> Bool {
        let marker = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        guard FileManager.default.fileExists(atPath: marker.path) else { return false }
        // Some providers expose the placeholder before the download API can resolve its URL.
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return true
    }

    static func hasNetworkRoute() async -> Bool {
        let monitor = NWPathMonitor()
        let updates = AsyncStream<Bool> { continuation in
            monitor.pathUpdateHandler = { path in
                continuation.yield(path.status == .satisfied)
                continuation.finish()
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "org.qgpl.qmacs.cloud-connectivity"))
        }
        for await available in updates { return available }
        return false
    }

    /// iCloud can advertise an existing document before materializing its file or a local placeholder.
    @MainActor static func discoverCloudVault(at target: URL) async throws -> Bool {
        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(format: "%K == %@", NSMetadataItemFSNameKey, target.lastPathComponent)
        query.operationQueue = .main
        let (events, signal) = AsyncStream<Bool>.makeStream()
        let center = NotificationCenter.default
        let observer = center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in
            signal.yield(true)
        }
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            signal.yield(false)
        }
        defer {
            query.stop()
            center.removeObserver(observer)
            timeout.cancel()
            signal.finish()
        }
        guard query.start() else { throw CloudVaultAccessError.inventoryUnavailable }
        for await gathered in events {
            try Task.checkCancellation()
            guard gathered else { throw CloudVaultAccessError.inventoryUnavailable }
            query.disableUpdates()
            let expected = target.standardizedFileURL.resolvingSymlinksInPath()
            for case let item as NSMetadataItem in query.results {
                guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else {
                    throw CloudVaultAccessError.inventoryUnavailable
                }
                if url.standardizedFileURL.resolvingSymlinksInPath() == expected {
                    try FileManager.default.startDownloadingUbiquitousItem(at: url)
                    return true
                }
            }
            return false
        }
        throw CancellationError()
    }
}
