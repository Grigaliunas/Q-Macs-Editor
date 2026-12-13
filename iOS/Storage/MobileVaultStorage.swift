import Foundation

enum MobileVaultProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case iCloud, googleDrive, dropbox, gitHub, git, other

    var id: Self { self }

    var title: String {
        switch self {
        case .iCloud: return "iCloud Drive"
        case .googleDrive: return "Google Drive"
        case .dropbox: return "Dropbox"
        case .gitHub: return "GitHub repository"
        case .git: return "Git working copy"
        case .other: return "Other Files location"
        }
    }

    var instructions: String {
        switch self {
        case .iCloud:
            return "Uses iCloud Drive › Qmacs Editor › vault.qmacs on devices signed in to your Apple Account."
        case .googleDrive, .dropbox:
            return "Enable \(title) in Files, then select your vault file or a folder from that location. A new vault can be created in a writable folder."
        case .gitHub:
            return "Sync the encrypted vault directly to a file on a GitHub branch."
        case .git:
            return "Select a file or folder in a checked-out repository from a Git client such as Working Copy. Pull changes before editing, then commit and push in your Git client."
        case .other:
            return "Select an existing vault file or a writable folder in Files."
        }
    }
}

struct MobileVaultSnapshot: Sendable {
    let data: Data?
    let locationID: String
    fileprivate let gitSHA: String?
}

enum MobileVaultStorageError: LocalizedError {
    case iCloudUnavailable, cloudInventoryUnavailable, locationChanged, fileChanged, cloudConflict, downloading
    case invalidSelection, missingSelectedFile, inaccessibleLocation

    var errorDescription: String? {
        switch self {
        case .iCloudUnavailable:
            return "iCloud Drive is unavailable. Sign in to iCloud and enable iCloud Drive, or choose another vault location."
        case .cloudInventoryUnavailable: return "The iCloud Drive document list is unavailable. Check your connection and try again before creating a vault."
        case .locationChanged: return "The selected vault location changed. Reopen it before saving."
        case .fileChanged: return "The vault changed in another app or on another device. Keep a copy of your edits before reloading."
        case .cloudConflict: return "iCloud has conflicting versions of this vault. Keep your edits and resolve the versions before saving."
        case .downloading: return "iCloud is downloading the latest vault. Try again when the download finishes."
        case .invalidSelection: return "Choose a folder or an existing .qmacs vault file."
        case .missingSelectedFile: return "The selected vault file is missing. Choose it again in Files."
        case .inaccessibleLocation: return "The saved vault location is unavailable. Choose it again in Settings."
        }
    }
}

/// All providers store the same encrypted vault bytes. The local base or the Git blob SHA
/// travels with each snapshot so an edit cannot silently replace a concurrent change.
actor MobileVaultStorage {
    private enum Selection: Codable {
        case cloud
        case files(provider: MobileVaultProvider, bookmark: Data, isDirectory: Bool, id: String)
        case gitHub(configuration: MobileGitHubConfiguration, id: String)

        var provider: MobileVaultProvider {
            switch self {
            case .cloud: return .iCloud
            case let .files(provider, _, _, _): return provider
            case .gitHub: return .gitHub
            }
        }
    }

    private struct FileDestination {
        let file: URL
        let isSelectedFile: Bool
        let id: String
    }

    typealias CloudFolder = CloudVaultDocuments.Folder

    private let defaults: UserDefaults
    private let networkAvailable: @Sendable () async -> Bool
    private let cloudInventory: @Sendable (URL) async throws -> Bool
    private let cloudFolder: @Sendable () throws -> CloudFolder
    private let setting = "mobileVaultLocation.v1"
    private static let vaultName = "vault.qmacs"

    init(defaults: UserDefaults = .standard,
         networkAvailable: @escaping @Sendable () async -> Bool = { await CloudVaultDocuments.hasNetworkRoute() },
         cloudInventory: @escaping @Sendable (URL) async throws -> Bool = { try await CloudVaultDocuments.discoverCloudVault(at: $0) },
         cloudFolder: @escaping @Sendable () throws -> CloudFolder = { try CloudVaultDocuments.defaultCloudFolder() }) {
        self.defaults = defaults
        self.networkAvailable = networkAvailable
        self.cloudInventory = cloudInventory
        self.cloudFolder = cloudFolder
    }

    private func cloudContainsVault(locationID expectedID: String) async throws -> Bool {
        guard await networkAvailable() else { throw MobileVaultStorageError.cloudInventoryUnavailable }
        let cloud = try cloudFolder()
        guard "iCloud:" + cloud.identity == expectedID else { throw MobileVaultStorageError.locationChanged }
        let exists = try await cloudInventory(cloud.directory.appendingPathComponent(Self.vaultName))
        guard try locationID() == expectedID else { throw MobileVaultStorageError.locationChanged }
        return exists
    }

    private func selection() throws -> Selection {
        guard let value = defaults.object(forKey: setting) else { return .cloud }
        guard let data = value as? Data, let saved = try? PropertyListDecoder().decode(Selection.self, from: data) else {
            throw MobileVaultStorageError.inaccessibleLocation
        }
        return saved
    }

    private func persist(_ selection: Selection) throws {
        defaults.set(try PropertyListEncoder().encode(selection), forKey: setting)
    }

    func provider() -> MobileVaultProvider {
        (try? selection().provider) ?? .other
    }

    func selectICloud() throws { try persist(.cloud) }

    func selectGitHub(_ configuration: MobileGitHubConfiguration) throws {
        if case let .gitHub(existing, _) = try? selection(), existing == configuration { return }
        try persist(.gitHub(configuration: configuration, id: UUID().uuidString))
    }

    func gitHubConfiguration() -> MobileGitHubConfiguration? {
        if case let .gitHub(configuration, _) = try? selection() { return configuration }
        return nil
    }

    func select(_ provider: MobileVaultProvider, url: URL, isDirectory: Bool) throws {
        guard provider != .iCloud, provider != .gitHub, url.isFileURL,
              isDirectory || url.pathExtension.lowercased() == "qmacs" else {
            throw MobileVaultStorageError.invalidSelection
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == isDirectory else {
            throw MobileVaultStorageError.invalidSelection
        }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        try persist(.files(provider: provider, bookmark: bookmark, isDirectory: isDirectory, id: UUID().uuidString))
    }

    func locationID() throws -> String {
        switch try selection() {
        case .cloud: return "iCloud:" + (try cloudFolder().identity)
        case let .files(_, _, _, id), let .gitHub(_, id): return id
        }
    }

    func read() async throws -> MobileVaultSnapshot {
        let selected = try selection()
        if case let .gitHub(configuration, id) = selected {
            let result = try await GitHubVaultTransport().read(configuration)
            guard try locationID() == id else { throw MobileVaultStorageError.locationChanged }
            return MobileVaultSnapshot(data: result.data, locationID: id, gitSHA: result.sha)
        }
        func readFile() throws -> MobileVaultSnapshot {
            try withFileDestination(selected) { destination in
                let bytes = try Self.readCoordinated(destination)
                return MobileVaultSnapshot(data: bytes, locationID: destination.id, gitSHA: nil)
            }
        }
        let snapshot = try readFile()
        if case .cloud = selected, snapshot.data == nil {
            let exists = try await cloudContainsVault(locationID: snapshot.locationID)
            let latest = try readFile()
            guard latest.locationID == snapshot.locationID else { throw MobileVaultStorageError.locationChanged }
            if latest.data == nil && exists { throw MobileVaultStorageError.downloading }
            return latest
        }
        return snapshot
    }

    @discardableResult
    func write(_ encryptedData: Data, replacing base: MobileVaultSnapshot) async throws -> MobileVaultSnapshot {
        guard encryptedData.count <= FileVaultService.maximumVaultFileBytes else { throw VaultFormatError.oversizedFile }
        let selected = try selection()
        if case let .gitHub(configuration, id) = selected {
            guard id == base.locationID else { throw MobileVaultStorageError.locationChanged }
            let sha = try await GitHubVaultTransport().write(encryptedData, to: configuration, expectedSHA: base.gitSHA)
            guard try locationID() == id else { throw MobileVaultStorageError.locationChanged }
            return MobileVaultSnapshot(data: encryptedData, locationID: id, gitSHA: sha)
        }
        // Check the cloud inventory again in case a remote vault appeared since the empty snapshot.
        if case .cloud = selected, base.data == nil {
            if try await cloudContainsVault(locationID: base.locationID) { throw MobileVaultStorageError.fileChanged }
        }
        return try withFileDestination(selected) { destination in
            guard destination.id == base.locationID else { throw MobileVaultStorageError.locationChanged }
            let coordinator = NSFileCoordinator()
            var error: NSError?
            var result: Result<Void, Error>?
            coordinator.coordinate(writingItemAt: destination.file, options: .forReplacing, error: &error) { url in
                result = Result {
                    let current = try Self.currentBytes(at: url, selectedFile: destination.isSelectedFile)
                    guard current == base.data else { throw MobileVaultStorageError.fileChanged }
                    try encryptedData.write(to: url, options: .atomic)
                }
            }
            if let error { throw error }
            guard let result else { throw MobileVaultStorageError.inaccessibleLocation }
            try result.get()
            return MobileVaultSnapshot(data: encryptedData, locationID: destination.id, gitSHA: nil)
        }
    }

    private func withFileDestination<T>(_ selection: Selection, operation: (FileDestination) throws -> T) throws -> T {
        switch selection {
        case .cloud:
            let cloud = try cloudFolder()
            try FileManager.default.createDirectory(at: cloud.directory, withIntermediateDirectories: true)
            return try operation(FileDestination(file: cloud.directory.appendingPathComponent(Self.vaultName),
                                                 isSelectedFile: false, id: "iCloud:" + cloud.identity))
        case let .files(provider, bookmark, isDirectory, id):
            var stale = false
            let url = try URL(resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == isDirectory else {
                throw MobileVaultStorageError.inaccessibleLocation
            }
            if stale {
                let fresh = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
                try persist(.files(provider: provider, bookmark: fresh, isDirectory: isDirectory, id: id))
            }
            return try operation(FileDestination(file: isDirectory ? url.appendingPathComponent(Self.vaultName) : url,
                                                 isSelectedFile: !isDirectory, id: id))
        case .gitHub:
            throw MobileVaultStorageError.invalidSelection
        }
    }

    private static func readCoordinated(_ destination: FileDestination) throws -> Data? {
        var error: NSError?
        var result: Result<Data?, Error>?
        NSFileCoordinator().coordinate(readingItemAt: destination.file, options: [], error: &error) { url in
            result = Result { try currentBytes(at: url, selectedFile: destination.isSelectedFile) }
        }
        if let error {
            if isMissing(error) && !destination.isSelectedFile {
                // Some providers report a missing child before running the accessor.
                // Only interpret that as a new vault if its parent is still accessible.
                guard try destination.file.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                    throw MobileVaultStorageError.inaccessibleLocation
                }
                try ensureNoPlaceholder(at: destination.file)
                return nil
            }
            throw error
        }
        guard let result else { throw MobileVaultStorageError.inaccessibleLocation }
        return try result.get()
    }

    private static func currentBytes(at url: URL, selectedFile: Bool) throws -> Data? {
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
                                                         .ubiquitousItemHasUnresolvedConflictsKey, .ubiquitousItemDownloadingErrorKey])
            if values.ubiquitousItemHasUnresolvedConflicts == true ||
                !(NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).isEmpty {
                throw MobileVaultStorageError.cloudConflict
            }
            if let error = values.ubiquitousItemDownloadingError { throw error }
            if values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus, status != .current {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
                throw MobileVaultStorageError.downloading
            }
            if let size = values.fileSize, size > FileVaultService.maximumVaultFileBytes { throw VaultFormatError.oversizedFile }
            return try PrivateFileStorage.read(at: url, maxBytes: FileVaultService.maximumVaultFileBytes)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw VaultFormatError.oversizedFile
        } catch {
            guard isMissing(error) else { throw error }
            if selectedFile { throw MobileVaultStorageError.missingSelectedFile }
            try ensureNoPlaceholder(at: url)
            return nil
        }
    }

    private static func ensureNoPlaceholder(at url: URL) throws {
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        if FileManager.default.fileExists(atPath: placeholder.path) {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw MobileVaultStorageError.downloading
        }
    }

    private static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError))
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT))
    }
}
