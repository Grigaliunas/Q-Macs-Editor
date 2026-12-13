import Foundation

enum VaultLocationMode: String, Codable {
    case iCloud, manual
}

/// Preferences only. Credentials and document contents never belong in this file.
struct WorkspaceConfiguration: Codable, Equatable {
    var version = 1
    var themeID = EditorTheme.qMacs.id
    var syntaxID = SyntaxProfile.automatic.id
    var customThemeJSON = EditorTheme.customTemplate
    var defaultFilesDirectory = UserDirectories.home.appendingPathComponent("Documents", isDirectory: true).path
    // Kept for older configurations and explicit folder choices. iCloud URLs are resolved per account.
    var vaultDirectory = FileVaultService.defaultDirectoryURL.path {
        didSet { if vaultDirectory != oldValue { vaultLocationMode = .manual } }
    }
    private var storedVaultLocationMode: VaultLocationMode? = .iCloud
    var vaultLocationMode: VaultLocationMode {
        get { storedVaultLocationMode ?? .iCloud }
        set { storedVaultLocationMode = newValue }
    }
    var needsVaultLocationMigration: Bool { storedVaultLocationMode == nil }
    var defaultFilesBookmark: Data?
    var vaultBookmark: Data?
    var autoLockMinutes = 10.0

    private enum CodingKeys: String, CodingKey {
        case version, themeID, syntaxID, customThemeJSON, defaultFilesDirectory, vaultDirectory
        case storedVaultLocationMode = "vaultLocationMode"
        case defaultFilesBookmark, vaultBookmark, autoLockMinutes
    }
}
