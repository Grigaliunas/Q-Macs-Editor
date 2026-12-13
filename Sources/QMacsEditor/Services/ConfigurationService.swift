import Foundation

struct ConfigurationService {
    let directory: URL
    let scopedDirectory: URL?
    private let legacyVaultDirectory: URL
    var fileURL: URL { directory.appendingPathComponent("config.json") }
    static let accessBookmarkKey = "qmacs.configuration.accessBookmark"

    // The global config may require a separate sandbox grant. Preserve just the vault choice
    // in the app's preferences so that choosing a folder works without that grant.
    private struct VaultSelection: Codable, Equatable {
        let mode: VaultLocationMode
        let directory: String
        let bookmark: Data?
        let pending: Bool

        init(_ configuration: WorkspaceConfiguration, pending: Bool) {
            mode = configuration.vaultLocationMode
            directory = configuration.vaultDirectory
            bookmark = mode == .manual ? configuration.vaultBookmark : nil
            self.pending = pending
        }

        func apply(to configuration: inout WorkspaceConfiguration) {
            configuration.vaultDirectory = directory
            configuration.vaultBookmark = bookmark
            configuration.vaultLocationMode = mode
        }
    }

    private var selectionKey: String { "qmacs.vault.selection.v1:" + fileURL.standardizedFileURL.path }

    /// The real user's home is intentional: sandbox NSHomeDirectory points inside the container.
    static var defaultDirectoryURL: URL {
        UserDirectories.home.appendingPathComponent(".qmacs", isDirectory: true)
    }

    init(directory: URL? = nil, bootstrapDefaults: UserDefaults = .standard,
         legacyVaultDirectory: URL = FileVaultService.defaultDirectoryURL) {
        self.legacyVaultDirectory = legacyVaultDirectory
        if let directory {
            self.directory = directory
            scopedDirectory = nil
        } else if let bookmark = bootstrapDefaults.data(forKey: Self.accessBookmarkKey),
                  let resolved = try? Self.resolve(bookmark),
                  resolved.url.standardizedFileURL == Self.defaultDirectoryURL.standardizedFileURL {
            self.directory = resolved.url
            scopedDirectory = resolved.url
            if resolved.isStale, let refreshed = try? Self.bookmark(for: resolved.url) {
                bootstrapDefaults.set(refreshed, forKey: Self.accessBookmarkKey)
            }
        } else {
            self.directory = Self.defaultDirectoryURL
            scopedDirectory = nil
        }
    }

    func load(legacyDefaults: UserDefaults = .standard) throws -> WorkspaceConfiguration {
        var configuration: WorkspaceConfiguration
        let cached = cachedSelection(in: legacyDefaults)
        var requiresWrite = false
        do {
            configuration = try readConfiguration()
            if configuration.needsVaultLocationMigration {
                configuration.vaultLocationMode = legacyLocationMode(for: configuration)
                requiresWrite = true
            }
            if let pending = cached, pending.pending {
                pending.apply(to: &configuration)
                requiresWrite = true
            }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            configuration = initialConfiguration(legacyDefaults: legacyDefaults)
            try save(configuration)
            try? remember(configuration, pending: false, in: legacyDefaults)
            return configuration
        }
        if requiresWrite {
            do { try save(configuration) }
            catch {
                // Reading an existing manual location must still work when the JSON is read-only.
                try? remember(configuration, pending: cached?.pending == true, in: legacyDefaults)
                return configuration
            }
        }
        try? remember(configuration, pending: false, in: legacyDefaults)
        return configuration
    }

    func initialConfiguration(legacyDefaults: UserDefaults = .standard) -> WorkspaceConfiguration {
        var configuration = WorkspaceConfiguration()
        configuration.themeID = legacyDefaults.string(forKey: "qmacs.editor.theme") ?? configuration.themeID
        configuration.syntaxID = legacyDefaults.string(forKey: "qmacs.editor.syntax") ?? configuration.syntaxID
        configuration.customThemeJSON = legacyDefaults.string(forKey: "qmacs.editor.customThemeJSON") ?? configuration.customThemeJSON
        configuration.vaultDirectory = legacyDefaults.string(forKey: "qmacs.vault.directory") ?? legacyVaultDirectory.path
        if let selection = cachedSelection(in: legacyDefaults) {
            selection.apply(to: &configuration)
        } else {
            configuration.vaultLocationMode = legacyLocationMode(for: configuration)
        }
        if legacyDefaults.object(forKey: "autoLockMinutes") != nil {
            configuration.autoLockMinutes = min(60, max(1, legacyDefaults.double(forKey: "autoLockMinutes")))
        }
        return configuration
    }

    private func readConfiguration() throws -> WorkspaceConfiguration {
        let configuration = try JSONDecoder().decode(WorkspaceConfiguration.self, from: Data(contentsOf: fileURL))
        try validate(configuration)
        return configuration
    }

    private func legacyLocationMode(for configuration: WorkspaceConfiguration) -> VaultLocationMode {
        let selected = URL(fileURLWithPath: configuration.vaultDirectory, isDirectory: true).standardizedFileURL
        guard configuration.vaultBookmark == nil, selected.path == legacyVaultDirectory.standardizedFileURL.path else {
            return .manual
        }
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: selected.path)
            let service = FileVaultService()
            let existing = Set([service.vaultURL(in: selected).lastPathComponent,
                                service.backupURL(in: selected).lastPathComponent, VaultIO.recoveryDraftFilename])
            for name in names {
                if existing.contains(name) { return .manual }
                if name.hasPrefix("Qmacs-Recovery-"),
                   FileManager.default.fileExists(atPath: service.vaultURL(in: selected.appendingPathComponent(name)).path) {
                    return .manual
                }
            }
            return .iCloud
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .iCloud
        } catch {
            // An inaccessible old folder may still contain the user's only vault.
            return .manual
        }
    }

    private func cachedSelection(in defaults: UserDefaults) -> VaultSelection? {
        guard let data = defaults.data(forKey: selectionKey),
              let selection = try? PropertyListDecoder().decode(VaultSelection.self, from: data),
              selection.directory.hasPrefix("/") else { return nil }
        return selection
    }

    private func remember(_ configuration: WorkspaceConfiguration, pending: Bool, in defaults: UserDefaults) throws {
        let selection = VaultSelection(configuration, pending: pending)
        if cachedSelection(in: defaults) == selection && !pending { return }
        let data = try PropertyListEncoder().encode(selection)
        let previous = defaults.data(forKey: selectionKey)
        defaults.set(data, forKey: selectionKey)
        guard defaults.synchronize(), defaults.data(forKey: selectionKey) == data else {
            if let previous { defaults.set(previous, forKey: selectionKey) }
            else { defaults.removeObject(forKey: selectionKey) }
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func saveVaultSelection(_ configuration: WorkspaceConfiguration, defaults: UserDefaults) throws {
        try validate(configuration)
        let selection = VaultSelection(configuration, pending: true)
        var stored: WorkspaceConfiguration
        do {
            do { stored = try readConfiguration() }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                stored = configuration
            }
            selection.apply(to: &stored)
            try save(stored)
        } catch {
            try remember(configuration, pending: true, in: defaults)
            return
        }
        // The JSON write above succeeded even if the host cannot cache preferences.
        try? remember(configuration, pending: false, in: defaults)
    }

    func save(_ configuration: WorkspaceConfiguration) throws {
        try validate(configuration)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        // A malformed existing file is retained before a user explicitly saves new preferences.
        if let existing = try? Data(contentsOf: fileURL), !isValid(existing) {
            let backup = directory.appendingPathComponent("config-invalid-\(UUID().uuidString).json")
            try existing.write(to: backup, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        try data.write(to: fileURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func validate(_ configuration: WorkspaceConfiguration) throws {
        guard configuration.version == 1, (1...60).contains(configuration.autoLockMinutes),
              configuration.defaultFilesDirectory.hasPrefix("/"), configuration.vaultDirectory.hasPrefix("/") else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func isValid(_ data: Data) -> Bool {
        guard let configuration = try? JSONDecoder().decode(WorkspaceConfiguration.self, from: data) else { return false }
        return (try? validate(configuration)) != nil
    }

    static func bookmark(for directory: URL) throws -> Data {
        try directory.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolve(_ bookmark: Data?) throws -> (url: URL, isStale: Bool)? {
        guard let bookmark else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }
}
