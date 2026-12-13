import AppKit
import CryptoKit
import Foundation
import Observation

private enum ThemeImportError: LocalizedError {
    case emptyName
    case invalidColor

    var errorDescription: String? {
        switch self {
        case .emptyName:
            "Theme name is required"
        case .invalidColor:
            "Theme colors must use #RRGGBB or #RRGGBBAA"
        }
    }
}

private enum VaultError: LocalizedError {
    case masterPasswordRequired
    case weakPassword(String)
    case unlockRequired
    case newPasswordRequired
    case newPasswordMismatch
    case totpSetupCodeRequired
    case invalidTOTPCode
    case securityKeyRequired
    case recoveredCopyRequired

    var errorDescription: String? {
        switch self {
        case .masterPasswordRequired:
            "Master password required"
        case .weakPassword(let message):
            message
        case .unlockRequired:
            "Unlock vault before changing password"
        case .newPasswordRequired:
            "New master password required"
        case .newPasswordMismatch:
            "New password confirmation does not match"
        case .totpSetupCodeRequired:
            "Enter the current TOTP code to confirm setup"
        case .invalidTOTPCode:
            "Invalid TOTP code"
        case .securityKeyRequired:
            "Security key code required"
        case .recoveredCopyRequired:
            "Choose Save Encrypted Copy and Lock to save this recovered vault in a new folder."
        }
    }
}

@MainActor
@Observable
final class WorkspaceStore {
    var buffers: [EditorBuffer] {
        // A Lisp query can read the title, text, or tags of any document in the workspace.
        didSet { invalidateLispDocumentResult() }
    }
    var selectedBufferID: EditorBuffer.ID? {
        didSet { if oldValue != selectedBufferID { invalidateLispDocumentResult() } }
    }
    var searchText = ""
    var isLocked = true
    var masterPassword = ""
    var newMasterPassword = ""
    var confirmNewMasterPassword = ""
    var mfaCode = ""
    var securityKeySetupCode = ""
    var selectedMFAMethod: VaultMFAMethod = .totp
    var totpSetupSecret = ""
    var statusMessage = "Vault locked"
    var lispScript = "(count-buffers)"
    var lispOutput = ""
    private(set) var lispDocumentResult: LispDocumentResult?
    private let lispRunner = LispDocumentRunner()
    private var lispWorker: Task<LispDocumentResult, Never>?
    var rqmodValidation: RqmodValidation = .empty
    var showInspector = false
    var showPreview = false
    var cryptoManifest: CryptoManifest = .unavailable
    var coreVersion = "Unavailable"
    var newFileKind: BufferKind = .note
    var newVaultBufferKind: BufferKind = .note
    // This selection is only used when creating a new image. Subsequent
    // writes use the size authenticated inside the open vault.
    var newVaultImageSizeMiB = VaultMetadata.defaultImageSizeMiB
    var selectedThemeID = EditorTheme.qMacs.id { didSet { persistConfiguration() } }
    var selectedSyntaxID = SyntaxProfile.automatic.id { didSet { persistConfiguration() } }
    var customThemeJSON = EditorTheme.customTemplate { didSet { persistConfiguration() } }
    var customTheme: EditorTheme?
    private var cloudLocation: CloudVaultLocation?
    private var cloudHeader: VaultMetadata?
    private var vaultLocationError: String?
    private var cloudLookupID: UUID?
    private var scopedVaultDirectory: URL?
    var defaultFilesDirectoryPath = WorkspaceConfiguration().defaultFilesDirectory { didSet { persistConfiguration() } }
    var autoLockMinutes = 10.0 { didSet { persistConfiguration() } }
    private(set) var vaultMetadata: VaultMetadata?
    var isBusy = false
    var operationDescription = ""
    private(set) var closedVaultBufferIDs: Set<String> = []

    private let vaultService = FileVaultService()
    private let vaultIO = VaultIO()
    private let cloudResolver: MacCloudVaultResolver
    private let locationDefaults: UserDefaults
    private var configurationService: ConfigurationService
    private var configuration = WorkspaceConfiguration()
    private var loadingConfiguration = true
    private var scopedDirectories: [URL] = []
    private var sessionPassword: String?
    private var vaultRevision: VaultRevision?
    private var lockedDraft: LockedDraft?
    private(set) var offersVaultRecoveryCopy = false
    var hasLockedDraft: Bool { lockedDraft != nil }
    var canUnlockVault: Bool { hasLockedDraft || vaultExists }
    private var lockRequested = false
    private var cloudAccountChangePending = false
    private var folderAccessWarning: String?
    private var savedBuffers: [String: EditorBuffer] = [:]
    private var savedVaultIDs: Set<String> = []
    private var nextUntitledNumber = 2
    @ObservationIgnored private var draftJournal: DraftJournal?
    @ObservationIgnored private var draftTimer: Task<Void, Never>?
    @ObservationIgnored private var lastDraftWrite: Task<Void, Never>?
    @ObservationIgnored private var outstandingDraftWrites = 0
    @ObservationIgnored private var draftWriteErrors: [BufferLocation: String] = [:]
    @ObservationIgnored private var fileCheckpointRequested = false
    @ObservationIgnored private var vaultCheckpointRequested = false
    private var recoveredFileIDs: Set<String> = []
    private var recoveredVaultFile: URL?
    private var recoveredVaultOrigin: URL?
    private(set) var pendingCrashDrafts: [DraftRecoveryItem] = []
    private(set) var checkpointError: String?
    static let lockedVaultSelectionID = "__qmacs_locked_vault__"

    init(configurationService: ConfigurationService = ConfigurationService(), legacyDefaults: UserDefaults = .standard,
         recoveryRoot: URL? = nil, cloudResolver: MacCloudVaultResolver = MacCloudVaultResolver()) {
        self.configurationService = configurationService
        self.cloudResolver = cloudResolver
        self.locationDefaults = legacyDefaults
        let blank = EditorBuffer(title: "Untitled.md", body: "", kind: .note, location: .file)
        self.buffers = [blank]
        self.selectedBufferID = blank.id
        self.savedBuffers[blank.id] = blank
        if let directory = configurationService.scopedDirectory, directory.startAccessingSecurityScopedResource() {
            scopedDirectories.append(directory)
        }
        var configurationError: String?
        do {
            configuration = try configurationService.load(legacyDefaults: legacyDefaults)
        } catch {
            configuration = configurationService.initialConfiguration(legacyDefaults: legacyDefaults)
            configurationError = "Configuration unavailable. Open Settings to allow ~/.qmacs access or check config.json: \(error.localizedDescription)"
        }
        applyConfiguration()
        loadingConfiguration = false
        refreshCoreStatus()
        statusMessage = configurationError ?? folderAccessWarning ?? "New Markdown document"
        if let recoveryRoot {
            do {
                let journal = try DraftJournal(root: recoveryRoot)
                draftJournal = journal
                pendingCrashDrafts = journal.pending
            } catch { checkpointError = "Draft recovery is unavailable: \(error.localizedDescription)" }
        }
    }

    private func applyConfiguration() {
        folderAccessWarning = nil
        clearVaultLocation()
        selectedThemeID = configuration.themeID == Self.legacyOmarchyThemeID ? EditorTheme.qMacs.id : configuration.themeID
        selectedSyntaxID = configuration.syntaxID
        customThemeJSON = configuration.customThemeJSON
        defaultFilesDirectoryPath = configuration.defaultFilesDirectory
        autoLockMinutes = configuration.autoLockMinutes
        for isVault in [false, true] {
            if isVault && usesICloudVault { continue }
            let bookmark = isVault ? configuration.vaultBookmark : configuration.defaultFilesBookmark
            do {
                if let resolved = try ConfigurationService.resolve(bookmark) {
                    guard resolved.url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
                    if isVault {
                        scopedVaultDirectory = resolved.url
                        configuration.vaultDirectory = resolved.url.path
                        if resolved.isStale {
                            configuration.vaultBookmark = try ConfigurationService.bookmark(for: resolved.url)
                            try configurationService.saveVaultSelection(configuration, defaults: locationDefaults)
                        }
                    } else {
                        scopedDirectories.append(resolved.url)
                        defaultFilesDirectoryPath = resolved.url.path
                        configuration.defaultFilesDirectory = resolved.url.path
                        if resolved.isStale { configuration.defaultFilesBookmark = try ConfigurationService.bookmark(for: resolved.url) }
                    }
                }
            } catch {
                folderAccessWarning = "Folder access could not be restored; choose the folder again: \(error.localizedDescription)"
                if isVault { vaultLocationError = folderAccessWarning }
            }
        }
        applyCustomThemeJSON(announce: false, activate: false)
        if !availableThemes.contains(where: { $0.id == selectedThemeID }) { selectedThemeID = EditorTheme.qMacs.id }
        if !availableSyntaxes.contains(where: { $0.id == selectedSyntaxID }) { selectedSyntaxID = SyntaxProfile.automatic.id }
    }

    var configurationPath: String { configurationService.fileURL.path }
    var defaultFilesDirectoryURL: URL { URL(fileURLWithPath: defaultFilesDirectoryPath, isDirectory: true) }

    func authorizeConfigurationDirectory() {
        guard !isBusy, isLocked, !hasLockedDraft else { statusMessage = "Save pending vault changes and lock before loading configuration"; return }
        let target = ConfigurationService.defaultDirectoryURL
        let panel = NSOpenPanel()
        panel.title = "Allow Qmacs Configuration Folder"
        panel.message = "Select \(target.path) to store configuration. In a sandboxed build, macOS requires this one-time folder selection."
        panel.prompt = "Use .qmacs"
        panel.directoryURL = target
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        guard !isBusy, isLocked, !hasLockedDraft else { statusMessage = "Save pending vault changes and lock before loading configuration"; return }
        guard directory.standardizedFileURL == target.standardizedFileURL else {
            statusMessage = "Select the .qmacs folder in your home directory"
            return
        }
        do {
            let bookmark = try ConfigurationService.bookmark(for: directory)
            if directory.startAccessingSecurityScopedResource() { scopedDirectories.append(directory) }
            UserDefaults.standard.set(bookmark, forKey: ConfigurationService.accessBookmarkKey)
            configurationService = ConfigurationService(directory: directory)
            if FileManager.default.fileExists(atPath: configurationService.fileURL.path) {
                let loaded = try configurationService.load(legacyDefaults: locationDefaults)
                loadingConfiguration = true
                configuration = loaded
                applyConfiguration()
                loadingConfiguration = false
                Task { await refreshCloudVault() }
            } else { try configurationService.save(configuration) }
            statusMessage = "Configuration folder authorized"
        } catch { loadingConfiguration = false; statusMessage = "Configuration access failed: \(error.localizedDescription)" }
    }

    private func persistConfiguration() {
        guard !loadingConfiguration else { return }
        configuration.themeID = selectedThemeID
        configuration.syntaxID = selectedSyntaxID
        configuration.customThemeJSON = customThemeJSON
        configuration.defaultFilesDirectory = defaultFilesDirectoryPath
        configuration.autoLockMinutes = min(60, max(1, autoLockMinutes))
        do { try configurationService.save(configuration) }
        catch { statusMessage = "Configuration save failed: \(error.localizedDescription)" }
    }

    func chooseDefaultFilesDirectory() {
        guard let url = VaultDirectoryPicker.chooseDirectory(startingAt: defaultFilesDirectoryURL, forFiles: true) else { return }
        do {
            configuration.defaultFilesBookmark = try ConfigurationService.bookmark(for: url)
            if url.startAccessingSecurityScopedResource() { scopedDirectories.append(url) }
            defaultFilesDirectoryPath = url.path
            statusMessage = "Default file folder changed"
        } catch { statusMessage = "Folder selection failed: \(error.localizedDescription)" }
    }

    func resetDefaultFilesDirectory() {
        configuration.defaultFilesBookmark = nil
        defaultFilesDirectoryPath = WorkspaceConfiguration().defaultFilesDirectory
        statusMessage = "Default file folder reset to Documents"
    }

    func isBufferDirty(_ buffer: EditorBuffer) -> Bool {
        if recoveredFileIDs.contains(buffer.id) { return true }
        guard let saved = savedBuffers[buffer.id] else { return !buffer.body.isEmpty || buffer.encryptedSnapshot != nil }
        if buffer.location == .file {
            return buffer.body != saved.body || (buffer.sourcePath == nil && buffer.title != saved.title)
        }
        return buffer.title != saved.title || buffer.body != saved.body || buffer.kind != saved.kind
            || buffer.tags != saved.tags || buffer.encryptedSnapshot != saved.encryptedSnapshot
    }

    var hasUnsavedVaultChanges: Bool {
        let vaultBuffers = buffers.filter { $0.location == .vault }
        return Set(vaultBuffers.map(\.id)) != savedVaultIDs || vaultBuffers.contains(where: isBufferDirty)
    }

    private func markVaultSaved(_ saved: [EditorBuffer]) {
        savedBuffers = savedBuffers.filter { $0.value.location != .vault }
        savedVaultIDs = Set(saved.map(\.id))
        for buffer in saved { savedBuffers[buffer.id] = buffer }
    }

    private func beginOperation(_ description: String) -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        operationDescription = description
        return true
    }

    private func endOperation(refreshCloudWhenLocked: Bool = false) {
        isBusy = false
        operationDescription = ""
        if cloudAccountChangePending {
            cloudAccountChangePending = false
            lockRequested = false
            Task { await iCloudAccountChanged() }
            return
        }
        if lockRequested {
            lockRequested = false
            if !isLocked { Task { await lockVault() } }
        }
        if refreshCloudWhenLocked && usesICloudVault && isLocked && !hasLockedDraft {
            Task { await refreshCloudVault() }
        }
    }

    var filteredBuffers: [EditorBuffer] {
        filteredFileBuffers + filteredVaultBuffers
    }

    var filteredFileBuffers: [EditorBuffer] {
        filteredBuffers(in: .file)
    }

    var filteredVaultBuffers: [EditorBuffer] {
        filteredBuffers(in: .vault)
    }

    private func filteredBuffers(in location: BufferLocation) -> [EditorBuffer] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let locationBuffers = buffers.filter { $0.location == location && !closedVaultBufferIDs.contains($0.id) }
        guard !query.isEmpty else {
            return locationBuffers
        }

        return locationBuffers.filter { buffer in
            buffer.title.localizedCaseInsensitiveContains(query)
                || buffer.body.localizedCaseInsensitiveContains(query)
                || buffer.tags.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var selectedBuffer: EditorBuffer? {
        buffers.first { $0.id == selectedBufferID }
    }

    var isVaultPlaceholderSelected: Bool {
        selectedBufferID == Self.lockedVaultSelectionID
    }

    var availableThemes: [EditorTheme] {
        if let customTheme {
            return EditorTheme.builtIns + [customTheme]
        }
        return EditorTheme.builtIns
    }

    var selectedTheme: EditorTheme {
        availableThemes.first { $0.id == selectedThemeID } ?? EditorTheme.qMacs
    }

    var availableSyntaxes: [SyntaxProfile] {
        SyntaxProfile.builtIns
    }

    var selectedSyntaxProfile: SyntaxProfile {
        availableSyntaxes.first { $0.id == selectedSyntaxID } ?? .automatic
    }

    var activeSyntaxProfile: SyntaxProfile {
        guard selectedSyntaxID == SyntaxProfile.automatic.id else {
            return selectedSyntaxProfile
        }
        return selectedBuffer.map { SyntaxProfile.inferred(for: $0) } ?? .plain
    }

    var usesICloudVault: Bool { configuration.vaultLocationMode == .iCloud }

    var vaultDirectoryURL: URL? {
        if usesICloudVault { return cloudLocation?.directory }
        guard vaultLocationError == nil else { return nil }
        return scopedVaultDirectory ?? URL(fileURLWithPath: configuration.vaultDirectory, isDirectory: true)
    }

    var vaultDirectoryPath: String? { vaultDirectoryURL?.path }

    private func vaultDestination() throws -> (directory: URL, check: (@Sendable () throws -> Void)?) {
        guard let directory = vaultDirectoryURL else { throw CocoaError(.fileReadNoPermission) }
        return (directory, cloudLocation.map { cloudResolver.accountCheck(for: $0) })
    }

    /// Keep a late iCloud response from replacing a manually selected folder or a newer account.
    func refreshCloudVault(preferExistingVault: Bool = false) async {
        guard usesICloudVault, isLocked, !hasLockedDraft, !isBusy, cloudLookupID == nil else { return }
        let request = UUID()
        cloudLookupID = request
        let startingSelection = selectedBufferID
        defer { if cloudLookupID == request { cloudLookupID = nil } }
        do {
            let location = try await waitForCloudVault(request: request)
            let header = location.vaultExists ? await vaultIO.readMetadata(directory: location.directory) : nil
            guard cloudLookupID == request, isLocked, !isBusy else { return }
            cloudLocation = location
            cloudHeader = header
            vaultLocationError = nil
            if preferExistingVault, location.vaultExists, selectedBufferID == startingSelection,
               let buffer = selectedBuffer, buffer.location == .file, buffer.sourcePath == nil,
               buffer.body.isEmpty, !isBufferDirty(buffer) {
                selectedBufferID = Self.lockedVaultSelectionID
            }
        } catch {
            guard cloudLookupID == request, isLocked, !isBusy else { return }
            cloudLocation = nil
            cloudHeader = nil
            vaultLocationError = error.localizedDescription
        }
    }

    private func waitForCloudVault(request: UUID) async throws -> CloudVaultLocation {
        for delay in [1, 2, 4, 8] {
            do { return try await cloudResolver.resolve() }
            catch CloudVaultAccessError.downloading {
                guard cloudLookupID == request else { throw CancellationError() }
                cloudLocation = nil
                cloudHeader = nil
                vaultLocationError = "Downloading the iCloud vault…"
                try await Task.sleep(for: .seconds(delay))
                guard cloudLookupID == request else { throw CancellationError() }
            }
        }
        return try await cloudResolver.resolve()
    }

    func iCloudAccountChanged() async {
        guard usesICloudVault else { return }
        cloudLookupID = nil
        if isBusy { cloudAccountChangePending = true; return }
        if !isLocked { await lockVault() }
        guard usesICloudVault, isLocked, !hasLockedDraft else { return }
        clearVaultLocation()
        await refreshCloudVault()
    }

    private func clearVaultLocation() {
        cloudLookupID = nil
        cloudLocation = nil
        cloudHeader = nil
        vaultLocationError = nil
        scopedVaultDirectory?.stopAccessingSecurityScopedResource()
        scopedVaultDirectory = nil
        clearCredentialFields()
        regenerateTOTPSecret()
    }

    var vaultDirectoryDisplayPath: String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if recoveredVaultOrigin == nil, usesICloudVault { return "iCloud Drive › Qmacs Editor" }
        let displayPath = recoveredVaultOrigin?.path ?? configuration.vaultDirectory
        if displayPath == homePath {
            return "~"
        }
        if displayPath.hasPrefix(homePath + "/") {
            return "~" + displayPath.dropFirst(homePath.count)
        }
        return displayPath
    }

    var vaultExists: Bool {
        if usesICloudVault { return cloudLocation?.vaultExists == true }
        return vaultDirectoryURL.map { vaultService.exists(in: $0) } ?? false
    }

    var canCreateVault: Bool {
        isLocked && !hasLockedDraft && cloudLookupID == nil && vaultDirectoryURL != nil && !vaultExists
    }

    var canConvertVaultToImage: Bool {
        !isLocked && recoveredVaultFile == nil && vaultMetadata != nil && vaultMetadata?.imageSizeMiB == nil
    }

    var vaultFileStatus: String {
        if recoveredVaultFile != nil { return "Recovered copy · original vault preserved" }
        if let vaultLocationError { return vaultLocationError }
        if usesICloudVault && cloudLocation == nil { return "Checking iCloud Drive…" }
        if vaultExists { return "vault.qmacs" }
        return hasLockedDraft ? "Unavailable · pending changes in this session" : "Not created"
    }

    var vaultPasswordStorageSummary: String {
        displayedVaultMetadata?.passwordStorage ?? "encrypted verifier in vault.qmacs"
    }

    var displayedVaultMetadata: VaultMetadata? {
        // A pending recovery draft retains its own authentication policy.
        // Keep private image metadata out of the locked interface.
        if isLocked, vaultMetadata?.imageSizeMiB != nil { return nil }
        if let vaultMetadata { return vaultMetadata }
        if usesICloudVault { return cloudHeader }
        return vaultDirectoryURL.flatMap { vaultService.readMetadata(directory: $0) }
    }

    var vaultMFASummary: String {
        guard let metadata = displayedVaultMetadata else { return canUnlockVault ? "Checked on unlock" : selectedMFAMethod.title }
        return metadata.mfa.isEnabled ? metadata.mfa.method.title : "Disabled"
    }

    var showUnlockCode: Bool {
        // Image metadata is encrypted. The unlock check is enforced by
        // FileVaultService once the contents have been authenticated.
        isLocked && canUnlockVault && (displayedVaultMetadata?.mfa.isEnabled ?? true)
    }

    var mfaUnlockPrompt: String {
        switch displayedVaultMetadata?.mfa.method {
        case .some(.totp):
            "TOTP Code"
        case .some(.securityKey):
            "Security Key Code"
        case .some(VaultMFAMethod.none), nil:
            "TOTP or static key code (if enabled)"
        }
    }

    var vaultRotationCount: Int {
        displayedVaultMetadata?.rotationCount ?? 0
    }

    var masterPasswordStrength: PasswordStrength {
        PasswordStrength.evaluate(masterPassword)
    }

    var newMasterPasswordStrength: PasswordStrength {
        PasswordStrength.evaluate(newMasterPassword)
    }

    var totpSetupURI: String {
        TOTP.otpauthURI(secret: totpSetupSecret)
    }

    var vaultStatusTitle: String {
        isLocked ? "Locked Vault" : "Unlocked Vault"
    }

    var vaultStatusDetail: String {
        if isLocked {
            if hasLockedDraft { return "Unlock to recover unsaved changes" }
            if vaultDirectoryURL == nil { return vaultFileStatus }
            return vaultExists ? "Enter master password" : "Create a vault"
        }
        if let size = vaultMetadata?.imageSizeMiB { return "\(size) MiB · ML-KEM-1024" }
        return "Classic vault · XChaCha20-Poly1305"
    }

    var selectedBufferPathSummary: String {
        guard let selectedBuffer else {
            return "No buffer selected"
        }
        if selectedBuffer.location == .vault {
            return "Encrypted in vault.qmacs"
        }
        guard let sourcePath = selectedBuffer.sourcePath, !sourcePath.isEmpty else {
            return "Unsaved local buffer"
        }
        return abbreviatedPath(sourcePath)
    }

    var selectedBufferFileTypeSummary: String {
        guard let selectedBuffer else {
            return "None"
        }
        let fileExtension = URL(fileURLWithPath: selectedBuffer.sourcePath ?? selectedBuffer.title).pathExtension
        return "\(selectedBuffer.kind.title) \(fileExtension.isEmpty ? selectedBuffer.kind.fileExtensionLabel : "." + fileExtension)"
    }

    var selectedBufferHasSourceFile: Bool {
        guard let selectedBuffer, selectedBuffer.location == .file else {
            return false
        }
        return !(selectedBuffer.sourcePath?.isEmpty ?? true)
    }

    var selectedBufferWordCount: Int {
        selectedBuffer?.body.split(whereSeparator: { $0.isWhitespace }).count ?? 0
    }

    var selectedBufferLineCount: Int {
        guard let body = selectedBuffer?.body, !body.isEmpty else {
            return 0
        }
        return body.components(separatedBy: .newlines).count
    }

    var selectedBufferCharacterCount: Int {
        selectedBuffer?.body.count ?? 0
    }

    @discardableResult
    func toggleLock() -> Task<Void, Never>? {
        if isLocked { return unlock() }
        return Task { await lockVault() }
    }

    @discardableResult
    func unlock() -> Task<Void, Never>? {
        guard isLocked, !isBusy else { return nil }
        selectedBufferID = Self.lockedVaultSelectionID
        guard canUnlockVault else { return nil }
        guard !masterPassword.isEmpty else { statusMessage = "Enter the master password to unlock the vault"; return nil }
        return Task { await unlockVault() }
    }

    func unlockVault(allowLegacyMigration: Bool = false) async {
        guard isLocked else { statusMessage = "Vault already unlocked"; return }
        guard !masterPassword.isEmpty else { statusMessage = "Master password required"; return }
        guard canUnlockVault, beginOperation("Unlocking vault…") else { return }
        defer { endOperation(refreshCloudWhenLocked: true) }
        let password = masterPassword
        do {
            if let lockedDraft {
                guard let metadata = vaultMetadata else { throw CocoaError(.fileReadCorruptFile) }
                let draft = try await vaultIO.unlockDraft(lockedDraft, password: password, code: mfaCode, metadata: metadata)
                buffers.append(contentsOf: draft.documents)
                markVaultSaved(draft.savedDocuments)
                closedVaultBufferIDs = draft.closedIDs
                selectedBufferID = draft.selection ?? draft.documents.first?.id ?? selectedBufferID
                self.lockedDraft = nil
                sessionPassword = password
                isLocked = false
                clearCredentialFields()
                regenerateTOTPSecret()
                statusMessage = "Unsaved vault changes recovered. Retry Save or save an encrypted copy."
                return
            }
            let destination = try vaultDestination()
            let loaded = try await vaultIO.load(password: password, code: mfaCode, directory: destination.directory,
                                                allowLegacyMigration: allowLegacyMigration, validateLocation: destination.check)
            try checkVaultDocumentIDs(loaded.buffers)
            buffers.removeAll { $0.location == .vault }
            buffers.append(contentsOf: loaded.buffers)
            vaultMetadata = loaded.metadata
            vaultRevision = loaded.revision
            sessionPassword = password
            isLocked = false
            closedVaultBufferIDs.removeAll()
            markVaultSaved(loaded.buffers)
            searchText = ""
            selectedBufferID = loaded.buffers.first?.id ?? Self.lockedVaultSelectionID
            clearCredentialFields()
            regenerateTOTPSecret()
            if (loaded.metadata?.version ?? 0) < VaultMetadata.currentVersion {
                try await persistVault()
                statusMessage = "Legacy vault imported. The encrypted original is in the backup."
            } else { statusMessage = "Vault unlocked · \(vaultStatusDetail)" }
        } catch {
            if hasLockedDraft {
                clearCredentialFields()
            } else {
                finishLock()
            }
            selectedBufferID = Self.lockedVaultSelectionID
            statusMessage = "Unlock failed: \(error.localizedDescription)"
        }
    }

    private func checkVaultDocumentIDs(_ documents: [EditorBuffer]) throws {
        let reserved = Set(buffers.lazy.filter { $0.location == .file }.map(\.id)).union([Self.lockedVaultSelectionID])
        guard reserved.isDisjoint(with: documents.lazy.map(\.id)) else { throw VaultFormatError.unsupportedFormat }
    }

    func importLegacyVault() {
        guard !hasLockedDraft else { statusMessage = "Unlock and save the pending vault changes first"; return }
        let alert = NSAlert()
        alert.messageText = "Import a legacy vault?"
        alert.informativeText = "Only use this for a trusted old vault. The encrypted original will be retained as a backup. Legacy files do not provide the current authenticated metadata checks."
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await unlockVault(allowLegacyMigration: true) }
    }

    func lock() { Task { await lockVault() } }

    func lockVault() async {
        if isBusy { lockRequested = true; return }
        guard !isLocked, beginOperation("Locking vault…") else { return }
        defer { endOperation(refreshCloudWhenLocked: true) }
        guard hasUnsavedVaultChanges || recoveredVaultFile != nil else {
            finishLock()
            await clearSavedVaultCheckpoint()
            return
        }
        guard let password = sessionPassword, let metadata = vaultMetadata, let revision = vaultRevision else {
            assertionFailure("An editable vault must have authenticated session state")
            return
        }
        let draft = currentVaultDraft()
        requestDraftCheckpoint(for: .vault, immediate: true)
        // Remove the editor, search context, preview and Undo contents before waiting for disk I/O.
        finishLock()
        do {
            guard recoveredVaultFile == nil else { throw VaultError.recoveredCopyRequired }
            let destination = try vaultDestination()
            _ = try await vaultIO.save(buffers: draft.documents, password: password, directory: destination.directory,
                                       metadata: metadata, expectedRevision: revision, validateLocation: destination.check)
            await clearSavedVaultCheckpoint()
        } catch {
            let reason = error.localizedDescription
            vaultMetadata = metadata
            vaultRevision = revision
            lockedDraft = .pending(draft)
            if let sealed = try? await vaultIO.protectDraft(draft, password: password) { lockedDraft = sealed }
            offersVaultRecoveryCopy = true
            selectedBufferID = Self.lockedVaultSelectionID
            statusMessage = "Vault locked with unsaved changes. Unlock to recover them. \(reason)"
            await lastDraftWrite?.value
        }
    }

    private func clearCredentialFields() {
        masterPassword = ""
        newMasterPassword = ""
        confirmNewMasterPassword = ""
        mfaCode = ""
        securityKeySetupCode = ""
        totpSetupSecret = ""
    }

    private func finishLock() {
        sessionPassword = nil
        vaultMetadata = nil
        cloudHeader = nil
        vaultRevision = nil
        lockedDraft = nil
        offersVaultRecoveryCopy = false
        clearCredentialFields()
        EditorTextCommands.purgeVaultHistory()
        savedBuffers = savedBuffers.filter { $0.value.location != .vault }
        buffers.removeAll { $0.location == .vault }
        savedVaultIDs.removeAll()
        closedVaultBufferIDs.removeAll()
        isLocked = true
        searchText = ""
        lispOutput = ""
        rqmodValidation = .empty
        if selectedBuffer == nil { selectedBufferID = Self.lockedVaultSelectionID }
        statusMessage = "Vault locked"
    }

    func createBuffer(kind: BufferKind = .note, location: BufferLocation = .file) {
        guard !isBusy else { return }
        guard location == .file || !isLocked else {
            statusMessage = "Unlock vault first"
            selectedBufferID = Self.lockedVaultSelectionID
            return
        }

        var title = kind.defaultFileName
        let names = Set(buffers.filter { $0.location == location }.map(\.title))
        while names.contains(title) {
            let base = URL(fileURLWithPath: kind.defaultFileName).deletingPathExtension().lastPathComponent
            title = "\(base) \(nextUntitledNumber).\(kind.preferredFileExtension)"
            nextUntitledNumber += 1
        }
        let buffer = EditorBuffer(
            title: title,
            body: defaultBody(for: kind),
            kind: kind,
            location: location,
            tags: kind.defaultTags
        )
        buffers.insert(buffer, at: 0)
        if location == .file && buffer.body.isEmpty { savedBuffers[buffer.id] = buffer }
        requestDraftCheckpoint(for: location)
        selectedBufferID = buffer.id
        statusMessage = location == .vault
            ? "\(kind.title) vault buffer created"
            : "\(kind.title) file created"
    }

    func createVaultBuffer(kind: BufferKind = .note) {
        createBuffer(kind: kind, location: .vault)
    }

    @MainActor
    func openTextFiles() { openFiles(at: BufferFileService.chooseTextFiles()) }

    func openFiles(at urls: [URL]) {
        var count = 0
        for url in urls {
            guard canUseAsLocalFile(url) else { continue }
            let identity = BufferFileService.canonicalFileIdentity(for: url)
            if let existing = buffers.first(where: { $0.location == .file && $0.sourcePath.map { BufferFileService.canonicalFileIdentity(for: URL(fileURLWithPath: $0)) } == identity }) {
                selectedBufferID = existing.id
                continue
            }
            do {
                let buffer = try BufferFileService.readBuffer(from: url)
                buffers.append(buffer)
                savedBuffers[buffer.id] = buffer
                selectedBufferID = buffer.id
                count += 1
            } catch { statusMessage = "Open file failed: \(error.localizedDescription)"; return }
        }
        if count > 0 { statusMessage = "\(count) file(s) opened" }
    }

    @MainActor
    func saveSelectedBuffer() {
        guard let selectedBuffer else {
            statusMessage = "No buffer selected"
            return
        }

        guard selectedBuffer.location == .file else {
            saveEncryptedVault()
            return
        }

        guard let sourcePath = selectedBuffer.sourcePath, !sourcePath.isEmpty else {
            saveSelectedBufferAs()
            return
        }

        do {
            guard canUseAsLocalFile(URL(fileURLWithPath: sourcePath)) else { return }
            let signature = try BufferFileService.write(selectedBuffer, to: URL(fileURLWithPath: sourcePath))
            if let index = buffers.firstIndex(where: { $0.id == selectedBuffer.id }) {
                buffers[index].diskSignature = signature
                savedBuffers[selectedBuffer.id] = buffers[index]
            }
            recoveredFileIDs.remove(selectedBuffer.id)
            requestDraftCheckpoint(for: .file, immediate: true)
            statusMessage = "File saved"
        } catch {
            statusMessage = "Save file failed: \(error.localizedDescription)"
        }
    }

    @MainActor
    func saveSelectedBufferAs() {
        guard let selectedBuffer else {
            statusMessage = "No buffer selected"
            return
        }

        guard selectedBuffer.location == .file else {
            statusMessage = "Vault buffers are saved inside vault.qmacs"
            return
        }

        let suggestedName = suggestedFileName(for: selectedBuffer)
        let currentDirectory = selectedBuffer.sourcePath
            .map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        guard let selection = BufferFileService.chooseSaveURL(
            suggestedName: suggestedName,
            kind: selectedBuffer.kind,
            directoryURL: currentDirectory ?? defaultFilesDirectoryURL
        ) else {
            return
        }

        do {
            guard let signature = try writeLocalBuffer(selectedBuffer, selection: selection) else { return }
            recordSavedFile(id: selectedBuffer.id, at: selection.url, signature: signature)
            statusMessage = "File saved as \(selection.url.lastPathComponent) (\(selection.kind.title))"
        } catch {
            statusMessage = "Save file failed: \(error.localizedDescription)"
        }
    }

    @MainActor
    func renameOrMoveSelectedFile() {
        guard let selectedBuffer else {
            statusMessage = "No buffer selected"
            return
        }

        guard selectedBuffer.location == .file else {
            statusMessage = "Vault buffers are named only inside vault.qmacs"
            return
        }

        let oldURL = selectedBuffer.sourcePath.map { URL(fileURLWithPath: $0) }
        let suggestedName = suggestedFileName(for: selectedBuffer)
        guard let selection = BufferFileService.chooseSaveURL(
            suggestedName: suggestedName,
            kind: selectedBuffer.kind,
            directoryURL: oldURL?.deletingLastPathComponent() ?? defaultFilesDirectoryURL,
            title: "Rename or Move File",
            message: "Choose a new file name and folder for the selected local file.",
            prompt: "Save"
        ) else {
            return
        }

        renameOrMoveFile(selectedBuffer, to: selection)
    }

    func renameOrMoveFile(_ file: EditorBuffer, to selection: BufferFileService.SaveSelection,
                          trashOriginal: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        let oldURL = file.sourcePath.map { URL(fileURLWithPath: $0) }
        do {
            guard oldURL.map(canUseAsLocalFile) ?? true,
                  let signature = try writeLocalBuffer(file, selection: selection) else { return }
            var retainedOriginal = false
            if let oldURL, BufferFileService.canonicalFileIdentity(for: oldURL) != BufferFileService.canonicalFileIdentity(for: selection.url) {
                let scopedURL = file.sourceBookmark.flatMap { try? BufferFileService.resolveSecurityScopedBookmark($0).url } ?? oldURL
                let hasAccess = scopedURL.startAccessingSecurityScopedResource()
                defer { if hasAccess { scopedURL.stopAccessingSecurityScopedResource() } }
                do {
                    if try BufferFileService.diskSignature(at: oldURL) == file.diskSignature {
                        try trashOriginal(oldURL)
                    } else {
                        retainedOriginal = true
                    }
                } catch {
                    retainedOriginal = true
                }
            }
            recordSavedFile(id: file.id, at: selection.url, signature: signature)
            statusMessage = retainedOriginal
                ? "New file saved; the original was retained because it changed or could not be moved to Trash"
                : "File renamed to \(selection.url.lastPathComponent) (\(selection.kind.title))"
        } catch {
            statusMessage = "Rename file failed: \(error.localizedDescription)"
        }
    }

    func createVault() { Task { await createVaultAsync() } }

    func createVaultAsync() async {
        guard canCreateVault, beginOperation("Creating vault…") else { return }
        defer { endOperation(refreshCloudWhenLocked: true) }
        let password = masterPassword
        let size = newVaultImageSizeMiB
        do {
            try requireStrongPassword(password)
            let destination = try vaultDestination()
            let metadata = try await vaultIO.createMetadata(password: password, method: selectedMFAMethod, secret: totpSetupSecret,
                                                             code: mfaCode, keyCode: securityKeySetupCode, imageSizeMiB: size)
            if let original = cloudLocation {
                let latest = try await cloudResolver.resolve()
                guard latest.accountID == original.accountID, latest.directory == original.directory else {
                    throw CloudVaultAccessError.changedAccount
                }
                cloudLocation = latest
                guard !latest.vaultExists else { throw VaultRevisionError.changedOnDisk }
            }
            let saved = try await vaultIO.save(buffers: [], password: password, directory: destination.directory,
                                               metadata: metadata, validateLocation: destination.check)
            if let location = cloudLocation {
                cloudLocation = CloudVaultLocation(directory: location.directory, accountID: location.accountID, vaultExists: true)
                cloudHeader = nil
            }
            vaultMetadata = saved.metadata
            vaultRevision = saved.revision
            sessionPassword = password
            isLocked = false
            selectedBufferID = Self.lockedVaultSelectionID
            searchText = ""
            markVaultSaved([])
            clearCredentialFields()
            regenerateTOTPSecret()
            statusMessage = "Vault created · \(vaultStatusDetail)"
        } catch {
            if error is VaultRevisionError || error is CloudVaultAccessError {
                clearCredentialFields()
                regenerateTOTPSecret()
            }
            statusMessage = "Create vault failed: \(error.localizedDescription)"
        }
    }

    func convertVaultToImage() async {
        guard canConvertVaultToImage, var metadata = vaultMetadata, beginOperation("Creating PQC vault image…") else { return }
        defer { endOperation() }
        let offeredRecovery = offersVaultRecoveryCopy
        metadata.imageSizeMiB = newVaultImageSizeMiB
        do {
            try await writeVaultDocuments(buffers.filter { $0.location == .vault }, metadata: metadata)
            cloudHeader = nil
            statusMessage = "PQC image created. The previous vault is in vault.qmacs.backup until the next save."
        } catch VaultFormatError.imageFull {
            offersVaultRecoveryCopy = offeredRecovery
            statusMessage = "The original vault is unchanged. Choose a larger image or reduce document contents and retry."
        } catch {
            statusMessage = "Conversion failed. \(error.localizedDescription)"
        }
    }

    func regenerateTOTPSecret() {
        do {
            totpSetupSecret = try TOTP.generateSecret()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    @MainActor
    func chooseVaultDirectory() {
        guard !hasLockedDraft else { statusMessage = "Unlock and save the pending vault changes before switching folders"; return }
        guard !isBusy, let directory = VaultDirectoryPicker.chooseDirectory(startingAt: vaultDirectoryURL ?? defaultFilesDirectoryURL) else { return }
        Task { await changeVaultLocation(to: directory) }
    }

    func resetVaultDirectory() {
        Task { await changeVaultLocation(to: nil) }
    }

    func changeVaultLocation(to directory: URL?) async {
        guard !isBusy, !hasLockedDraft else { return }
        if !isLocked { await lockVault() }
        guard isLocked, !hasLockedDraft, !isBusy else { return }
        let scoped = directory?.startAccessingSecurityScopedResource() == true
        do {
            var next = configuration
            if let directory {
                next.vaultBookmark = try ConfigurationService.bookmark(for: directory)
                next.vaultDirectory = directory.path
                next.vaultLocationMode = .manual
            } else {
                next.vaultBookmark = nil
                next.vaultLocationMode = .iCloud
            }
            try configurationService.saveVaultSelection(next, defaults: locationDefaults)
            clearVaultLocation()
            configuration = next
            if scoped { scopedVaultDirectory = directory }
            vaultMetadata = nil
            selectedBufferID = Self.lockedVaultSelectionID
            statusMessage = directory == nil ? "Using iCloud Drive" : "Vault folder selected"
            if directory == nil { await refreshCloudVault() }
        } catch {
            if scoped { directory?.stopAccessingSecurityScopedResource() }
            statusMessage = "Vault folder failed: \(error.localizedDescription)"
        }
    }

    func duplicateSelectedBuffer() {
        guard !isBusy else { return }
        guard let selectedBuffer else {
            return
        }

        var duplicate = selectedBuffer
        duplicate.id = UUID().uuidString
        duplicate.title = "\(selectedBuffer.title) Copy"
        duplicate.updatedAt = .now
        duplicate.sourcePath = nil
        duplicate.diskSignature = nil
        duplicate.sourceBookmark = nil
        buffers.insert(duplicate, at: 0)
        requestDraftCheckpoint(for: duplicate.location)
        selectedBufferID = duplicate.id
        statusMessage = "Buffer duplicated"
    }

    func moveSelectedFileToTrash() {
        guard let selectedBufferID, let selectedBuffer else {
            statusMessage = "No buffer selected"
            return
        }

        guard selectedBuffer.location == .file else {
            statusMessage = "Vault buffers stay inside vault.qmacs"
            return
        }

        guard let sourcePath = selectedBuffer.sourcePath, !sourcePath.isEmpty else {
            closeSelectedBuffer()
            return
        }
        guard canUseAsLocalFile(URL(fileURLWithPath: sourcePath)) else { return }

        let alert = NSAlert()
        alert.messageText = "Move \(selectedBuffer.title) to Trash?"
        alert.informativeText = isBufferDirty(selectedBuffer) ? "Unsaved edits will be discarded. The existing file can be recovered from Trash." : "The existing file can be recovered from Trash."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let source = URL(fileURLWithPath: sourcePath)
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            guard try BufferFileService.diskSignature(at: source) == selectedBuffer.diskSignature else { throw BufferFileError.fileChangedOnDisk(sourcePath) }
            try FileManager.default.trashItem(at: source, resultingItemURL: nil)
            EditorTextCommands.discardHistory(for: selectedBufferID)
            savedBuffers.removeValue(forKey: selectedBufferID)
            buffers.removeAll { $0.id == selectedBufferID }
            recoveredFileIDs.remove(selectedBufferID)
            requestDraftCheckpoint(for: .file, immediate: true)
            self.selectedBufferID = buffers.first(where: { $0.location == .file })?.id ?? buffers.first?.id
            statusMessage = "File moved to Trash"
        } catch {
            statusMessage = "Delete file failed: \(error.localizedDescription)"
        }
    }

    func closeSelectedBuffer() {
        guard !isBusy, let buffer = selectedBuffer else { return }
        if isBufferDirty(buffer) {
            let alert = NSAlert()
            alert.messageText = "Save changes to \(buffer.title)?"
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Discard")
            alert.addButton(withTitle: "Cancel")
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn { return }
            if answer == .alertFirstButtonReturn {
                if buffer.location == .vault {
                    Task {
                        guard beginOperation("Saving vault…") else { return }
                        defer { endOperation() }
                        do { try await persistVault(); closeBuffer(buffer) }
                        catch { statusMessage = "Close blocked: \(error.localizedDescription)" }
                    }
                    return
                }
                saveSelectedBuffer()
                guard let current = buffers.first(where: { $0.id == buffer.id }), !isBufferDirty(current), current.sourcePath != nil else { return }
            } else if buffer.location == .vault {
                if let saved = savedBuffers[buffer.id], let index = buffers.firstIndex(where: { $0.id == buffer.id }) { buffers[index] = saved }
                else { buffers.removeAll { $0.id == buffer.id } }
            }
        }
        closeBuffer(buffer)
    }

    private func closeBuffer(_ buffer: EditorBuffer) {
        EditorTextCommands.discardHistory(for: buffer.id)
        if buffer.location == .vault { closedVaultBufferIDs.insert(buffer.id) }
        else { buffers.removeAll { $0.id == buffer.id }; savedBuffers.removeValue(forKey: buffer.id) }
        recoveredFileIDs.remove(buffer.id)
        requestDraftCheckpoint(for: buffer.location, immediate: true)
        selectedBufferID = buffers.first(where: { !closedVaultBufferIDs.contains($0.id) })?.id
        statusMessage = "Document closed"
    }

    func showAllVaultBuffers() { closedVaultBufferIDs.removeAll() }

    func deleteSelectedVaultBuffer() {
        guard !isBusy, let buffer = selectedBuffer, buffer.location == .vault else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \(buffer.title) from the vault?"
        alert.informativeText = "The previous encrypted vault is retained as a backup. Closing a document does not delete it."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            guard beginOperation("Deleting vault document…") else { return }
            defer { endOperation() }
            let remaining = buffers.filter { $0.location == .vault && $0.id != buffer.id }
            do {
                try await writeVaultDocuments(remaining, metadata: vaultMetadata)
                buffers.removeAll { $0.id == buffer.id }
                EditorTextCommands.discardHistory(for: buffer.id)
                closedVaultBufferIDs.remove(buffer.id)
                if selectedBufferID == buffer.id { selectedBufferID = buffers.first?.id }
                statusMessage = "Vault document deleted"
            } catch { statusMessage = "Delete failed; document retained: \(error.localizedDescription)" }
        }
    }

    func prepareForTermination() async -> Bool {
        guard !isBusy else { statusMessage = "Wait for the vault operation to finish before quitting"; return false }
        guard !hasLockedDraft else { statusMessage = "Unlock and save the pending vault changes before quitting"; return false }
        for buffer in buffers.filter({ $0.location == .file && isBufferDirty($0) }) {
            selectedBufferID = buffer.id
            let alert = NSAlert()
            alert.messageText = "Save changes to \(buffer.title) before quitting?"
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Discard")
            alert.addButton(withTitle: "Cancel")
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn { return false }
            if answer == .alertFirstButtonReturn {
                saveSelectedBuffer()
                guard let current = buffers.first(where: { $0.id == buffer.id }), current.sourcePath != nil, !isBufferDirty(current) else { return false }
            }
        }
        if !isLocked { await lockVault() }
        guard isLocked, !hasLockedDraft else { return false }
        // All ordinary edits have now been saved or explicitly discarded.
        await flushDraftRecovery()
        if let draftJournal {
            do { try DraftJournal.remove(draftJournal.filesURL) }
            catch { checkpointError = "Could not clear closed drafts: \(error.localizedDescription)"; return false }
        }
        return true
    }

    func updateSelectedTitle(_ title: String) {
        guard !selectedBufferHasSourceFile else { return }
        mutateSelectedBuffer { buffer in
            buffer.title = title
        }
    }

    func updateSelectedBody(_ body: String) {
        mutateSelectedBuffer { buffer in
            buffer.body = body
        }
    }

    func updateSelectedKind(_ kind: BufferKind) {
        guard selectedBuffer?.location == .vault else { return }
        mutateSelectedBuffer { buffer in
            buffer.kind = kind
        }
    }

    func updateSelectedTags(_ tags: [String]) {
        guard selectedBuffer?.location == .vault else { return }
        mutateSelectedBuffer { buffer in
            buffer.tags = tags
        }
    }

    func selectTheme(_ id: String) {
        selectedThemeID = id
        statusMessage = "Theme: \(selectedTheme.name)"
    }

    func selectSyntax(_ id: String) {
        selectedSyntaxID = id
        statusMessage = "Syntax: \(selectedSyntaxProfile.title)"
    }

    func insertEditorSnippet(_ snippet: EditorSnippet) {
        guard !(isBusy && selectedBuffer?.location == .vault) else { return }
        guard selectedBuffer != nil else {
            statusMessage = "No buffer selected"
            return
        }

        let text = snippet.text()
        if !EditorTextCommands.insert(text) {
            mutateSelectedBuffer { buffer in
                buffer.body += text
            }
        }
        statusMessage = "Inserted \(snippet.title)"
    }

    func applyCustomThemeJSON(announce: Bool = true, activate: Bool = true) {
        do {
            let data = Data(customThemeJSON.utf8)
            var theme = try JSONDecoder().decode(EditorTheme.self, from: data)
            theme.id = normalizedCustomThemeID(theme.id)
            try validate(theme: theme)
            customTheme = theme
            if activate {
                selectedThemeID = theme.id
            }
            if announce {
                statusMessage = "Custom theme loaded"
            }
        } catch {
            customTheme = nil
            if announce {
                statusMessage = "Theme JSON error: \(error.localizedDescription)"
            }
        }
    }

    func resetCustomThemeTemplate() {
        customThemeJSON = EditorTheme.customTemplate
        applyCustomThemeJSON()
    }

    func changeMasterPassword() {
        Task {
            guard recoveredVaultFile == nil else { statusMessage = VaultError.recoveredCopyRequired.localizedDescription; return }
            guard let password = sessionPassword, let revision = vaultRevision, beginOperation("Changing password…") else { return }
            defer { endOperation() }
            do {
                try requireStrongPassword(newMasterPassword)
                guard newMasterPassword == confirmNewMasterPassword else { throw VaultError.newPasswordMismatch }
                let nextPassword = newMasterPassword
                let destination = try vaultDestination()
                let result = try await vaultIO.rotate(buffers: buffers.filter { $0.location == .vault }, metadata: vaultMetadata, oldPassword: password, newPassword: nextPassword, directory: destination.directory, expectedRevision: revision, validateLocation: destination.check)
                buffers.removeAll { $0.location == .vault }
                buffers.append(contentsOf: result.buffers)
                vaultMetadata = result.metadata
                vaultRevision = result.revision
                offersVaultRecoveryCopy = false
                sessionPassword = nextPassword
                markVaultSaved(result.buffers)
                await clearSavedVaultCheckpoint()
                newMasterPassword = ""
                confirmNewMasterPassword = ""
                statusMessage = "Master password changed"
            } catch {
                if error is VaultRevisionError { offersVaultRecoveryCopy = true }
                statusMessage = "Password change failed: \(error.localizedDescription)"
            }
        }
    }

    func configureMFA() {
        Task {
            guard let password = sessionPassword, let metadata = vaultMetadata, beginOperation("Updating unlock check…") else { return }
            defer { endOperation() }
            do {
                let next = try await vaultIO.mfaConfiguration(password: password, method: selectedMFAMethod, secret: totpSetupSecret, code: mfaCode, keyCode: securityKeySetupCode)
                let snapshot = buffers.filter { $0.location == .vault }
                try await writeVaultDocuments(snapshot, metadata: metadata.updatingMFA(next))
                mfaCode = ""
                securityKeySetupCode = ""
                regenerateTOTPSecret()
                statusMessage = "Supplemental unlock check updated"
            } catch { statusMessage = "Unlock check setup failed: \(error.localizedDescription)" }
        }
    }

    func saveEncryptedSnapshot() {
        guard let buffer = selectedBuffer, buffer.location == .vault else { statusMessage = "Encrypted snapshots belong to vault documents"; return }
        guard let password = sessionPassword else { statusMessage = "Unlock the vault to use encrypted snapshots"; return }
        Task {
            guard beginOperation("Encrypting snapshot…") else { return }
            defer { endOperation() }
            do {
                let envelope = try await vaultIO.encrypt(buffer.body, password: password)
                if let index = buffers.firstIndex(where: { $0.id == buffer.id }) { buffers[index].encryptedSnapshot = envelope }
                requestDraftCheckpoint(for: .vault)
                statusMessage = "Encrypted snapshot created; save the document to retain it"
            } catch { statusMessage = error.localizedDescription }
        }
    }

    func restoreEncryptedSnapshot() {
        guard let buffer = selectedBuffer, buffer.location == .vault, let snapshot = buffer.encryptedSnapshot else { statusMessage = "No vault snapshot"; return }
        guard let password = sessionPassword else { statusMessage = "Unlock vault first"; return }
        Task {
            guard beginOperation("Restoring snapshot…") else { return }
            defer { endOperation() }
            do {
                let plaintext = try await vaultIO.decrypt(snapshot, password: password)
                if let index = buffers.firstIndex(where: { $0.id == buffer.id }) { buffers[index].body = plaintext; buffers[index].updatedAt = .now }
                requestDraftCheckpoint(for: .vault)
                rqmodValidation = .empty
                statusMessage = "Snapshot restored"
            } catch { statusMessage = error.localizedDescription }
        }
    }

    func saveEncryptedVault() {
        if recoveredVaultFile != nil { chooseEncryptedCopyDestination(); return }
        Task { await saveVaultChanges() }
    }

    func saveVaultChanges() async {
        guard !isLocked, beginOperation("Saving vault…") else { return }
        defer { endOperation() }
        guard hasUnsavedVaultChanges else { statusMessage = "No unsaved vault changes"; return }
        do {
            try await persistVault()
            statusMessage = "Vault saved"
        } catch VaultFormatError.imageFull where vaultMetadata?.imageSizeMiB != VaultMetadata.imageSizesMiB.last {
            statusMessage = "The image is full. Reduce the contents or choose Save Encrypted Copy and Lock to create a larger image."
        } catch { statusMessage = "Vault save failed: \(error.localizedDescription)" }
    }

    func chooseEncryptedCopyDestination() {
        guard !isBusy, !isLocked, offersVaultRecoveryCopy,
              let directory = VaultDirectoryPicker.chooseRecoveryDestination() else { return }
        Task { await saveEncryptedCopyAndLock(in: directory) }
    }

    @discardableResult
    func saveEncryptedCopyAndLock(in directory: URL) async -> URL? {
        guard offersVaultRecoveryCopy, let password = sessionPassword, let metadata = vaultMetadata,
              beginOperation("Saving encrypted recovery copy…") else { return nil }
        defer { endOperation() }
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        do {
            let url = try await vaultIO.saveRecoveryCopy(buffers: buffers.filter { $0.location == .vault },
                                                        password: password, metadata: metadata, in: directory)
            finishLock()
            await clearSavedVaultCheckpoint()
            statusMessage = "Encrypted copy saved. To open it, choose this vault folder: \(url.deletingLastPathComponent().path)"
            return url
        } catch {
            statusMessage = "Encrypted copy failed; changes retained: \(error.localizedDescription)"
            return nil
        }
    }

    private func invalidateLispDocumentResult() {
        if let lispWorker {
            lispWorker.cancel()
            self.lispWorker = nil
        }
        if lispDocumentResult != nil { lispDocumentResult = nil }
    }

    var isRunningLispDocument: Bool { lispWorker != nil }

    var canRunCurrentLispDocument: Bool {
        guard let document = selectedBuffer else { return false }
        return document.kind == .lisp && !isBusy && !isRunningLispDocument && (document.location == .file || !isLocked)
    }

    @discardableResult
    func runCurrentLispDocument() -> Task<Void, Never>? {
        guard canRunCurrentLispDocument, let document = selectedBuffer else { return nil }
        lispDocumentResult = nil
        let worker = Task { [lispRunner, source = document.body, buffers] in
            await lispRunner.run(source, buffers: buffers)
        }
        lispWorker = worker
        return Task { [weak self] in
            let result = await worker.value
            guard !worker.isCancelled else { return }
            self?.lispWorker = nil
            self?.lispDocumentResult = result
        }
    }

    func runLisp() {
        do {
            lispOutput = try QMacsCoreBridge.evalLisp(script: lispScript, contextJSON: LispContext.encoded(for: buffers))
            statusMessage = "Lisp evaluated"
        } catch {
            lispOutput = error.localizedDescription
            statusMessage = "Lisp error"
        }
    }

    func validateSelectedRqmod() {
        guard let selectedBuffer else {
            return
        }

        do {
            rqmodValidation = try QMacsCoreBridge.validateRqmod(source: selectedBuffer.body)
            statusMessage = rqmodValidation.valid ? "RQmod valid" : "RQmod warnings"
        } catch {
            rqmodValidation = .empty
            statusMessage = error.localizedDescription
        }
    }

    private func refreshCoreStatus() {
        do {
            coreVersion = try QMacsCoreBridge.version()
            cryptoManifest = try QMacsCoreBridge.cryptoManifest()
        } catch {
            coreVersion = "Unavailable"
            cryptoManifest = .unavailable
            statusMessage = error.localizedDescription
        }
    }

    private func mutateSelectedBuffer(_ update: (inout EditorBuffer) -> Void) {
        guard let selectedBufferID else { return }
        mutateBuffer(id: selectedBufferID, update)
    }

    private func mutateBuffer(id: String, _ update: (inout EditorBuffer) -> Void) {
        guard let index = buffers.firstIndex(where: { $0.id == id }) else {
            return
        }
        guard !(isBusy && buffers[index].location == .vault) else { return }
        update(&buffers[index])
        rqmodValidation = .empty
        buffers[index].updatedAt = .now
        requestDraftCheckpoint(for: buffers[index].location)
    }

    private func canUseAsLocalFile(_ url: URL) -> Bool {
        let identity = BufferFileService.canonicalFileIdentity(for: url)
        if let root = draftJournal?.root,
           identity.hasPrefix(BufferFileService.canonicalFileIdentity(for: root) + "/") {
            statusMessage = "Use Review Drafts to open recovery files."
            return false
        }
        var protected = [configurationService.fileURL]
        if let directory = vaultDirectoryURL {
            protected += [vaultService.vaultURL(in: directory), vaultService.backupURL(in: directory)]
        }
        let configBackup = BufferFileService.canonicalFileIdentity(for: url.deletingLastPathComponent()) == BufferFileService.canonicalFileIdentity(for: configurationService.directory)
            && url.lastPathComponent.hasPrefix("config-invalid-")
        guard !configBackup, !protected.contains(where: { BufferFileService.canonicalFileIdentity(for: $0) == identity }) else {
            statusMessage = "This file is managed by Qmacs. Use Settings or the Vault commands."
            return false
        }
        return true
    }

    /// Save As and Rename share the same destination checks before writing or moving the original.
    func writeLocalBuffer(_ buffer: EditorBuffer, selection: BufferFileService.SaveSelection) throws -> String? {
        guard buffer.location == .file, canUseAsLocalFile(selection.url) else { return nil }
        let identity = BufferFileService.canonicalFileIdentity(for: selection.url)
        if let other = buffers.first(where: { candidate in
            candidate.id != buffer.id && candidate.location == .file && candidate.sourcePath.map {
                BufferFileService.canonicalFileIdentity(for: URL(fileURLWithPath: $0)) == identity
            } == true
        }) {
            statusMessage = "This file is already open in \(other.title). Choose another name or close that document first."
            return nil
        }
        var savedBuffer = buffer
        savedBuffer.kind = selection.kind
        return try BufferFileService.write(savedBuffer, to: selection.url, replacingDiskSignature: selection.targetDiskSignature)
    }

    private func persistVault() async throws {
        try await writeVaultDocuments(buffers.filter { $0.location == .vault }, metadata: vaultMetadata)
    }

    private func writeVaultDocuments(_ documents: [EditorBuffer], metadata: VaultMetadata?) async throws {
        guard recoveredVaultFile == nil else { throw VaultError.recoveredCopyRequired }
        guard !isLocked, let password = sessionPassword, let revision = vaultRevision else { throw VaultError.unlockRequired }
        do {
            let destination = try vaultDestination()
            let result = try await vaultIO.save(buffers: documents, password: password, directory: destination.directory,
                                                metadata: metadata, expectedRevision: revision, validateLocation: destination.check)
            vaultMetadata = result.metadata
            vaultRevision = result.revision
            markVaultSaved(documents)
            await clearSavedVaultCheckpoint()
            offersVaultRecoveryCopy = false
        } catch {
            offersVaultRecoveryCopy = true
            throw error
        }
    }

    private func requireStrongPassword(_ password: String) throws {
        guard !password.utf8.contains(0) else { throw QMacsCoreError.core("Passwords cannot contain NUL characters") }
        let strength = PasswordStrength.evaluate(password)
        guard strength.isStrong else { throw VaultError.weakPassword(strength.summary) }
    }

    private func normalizedCustomThemeID(_ id: String) -> String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseID = trimmed.isEmpty ? "custom-theme" : trimmed
        if EditorTheme.builtIns.contains(where: { $0.id == baseID }) {
            return "custom-\(baseID)"
        }
        return baseID
    }

    private func validate(theme: EditorTheme) throws {
        guard !theme.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ThemeImportError.emptyName
        }

        let values = [
            theme.background,
            theme.foreground,
            theme.secondary,
            theme.accent,
            theme.keyword,
            theme.type,
            theme.string,
            theme.number,
            theme.warning,
            theme.selection
        ]

        guard values.allSatisfy(Self.isHexColor) else {
            throw ThemeImportError.invalidColor
        }
    }

    private static func isHexColor(_ value: String) -> Bool {
        let cleaned = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))

        guard cleaned.count == 6 || cleaned.count == 8 else {
            return false
        }

        return UInt64(cleaned, radix: 16) != nil
    }

    private func abbreviatedPath(_ path: String) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if path == homePath {
            return "~"
        }
        if path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }

    private func suggestedFileName(for buffer: EditorBuffer) -> String {
        if let sourcePath = buffer.sourcePath, !sourcePath.isEmpty {
            return URL(fileURLWithPath: sourcePath).lastPathComponent
        }

        let trimmedTitle = buffer.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedTitle.isEmpty ? buffer.kind.defaultTitle : trimmedTitle
        let url = URL(fileURLWithPath: baseName)
        if !url.pathExtension.isEmpty {
            return baseName
        }
        return url
            .deletingPathExtension()
            .appendingPathExtension(buffer.kind.preferredFileExtension)
            .lastPathComponent
    }

    private func defaultBody(for kind: BufferKind) -> String {
        switch kind {
        case .note:
            ""
        case .dashboard:
            """
            # Dashboard

            - [ ] Add query
            - [ ] Add status block
            """
        case .lisp:
            "(list-titles)\n(word-count)"
        case .rqmod:
            Self.rqmodTemplate
        case .terminal:
            """
            # Terminal Log

            $
            """
        }
    }

    private func recordSavedFile(id: String, at url: URL, signature: String) {
        let suffix = url.pathExtension.lowercased()
        mutateBuffer(id: id) { buffer in
            buffer.diskSignature = signature
            buffer.kind = BufferKind.inferred(fromFileExtension: suffix)
            buffer.tags = BufferFileService.tags(for: suffix)
            buffer.sourceBookmark = try? BufferFileService.makeSecurityScopedBookmark(for: url)
            buffer.sourcePath = BufferFileService.canonicalFileIdentity(for: url)
            buffer.title = url.lastPathComponent
        }
        if let buffer = buffers.first(where: { $0.id == id }) { savedBuffers[id] = buffer }
        recoveredFileIDs.remove(id)
        requestDraftCheckpoint(for: .file, immediate: true)
    }

    private static let rqmodTemplate = """
    audit "qmacs-vault-migration" {
      targets = ["vault.local", "sync-relay.internal"]

      layers {
        transit { tls, ssh, certs }
        use     { openssl, jwt, runtime }
        rest    { vault, backups, kms }
      }

      score qars_ni {
        mosca { t_protect="24mo"; t_data="10y"; t_quantum="96mo" }
      }

      backend quantum {
        provider = spinqit
        emit = qasm2
        max_width = 3
      }

      output { formats = [json, cbom, qasm] }
    }
    """

    private static let themePreferenceKey = "qmacs.editor.theme"
    private static let syntaxPreferenceKey = "qmacs.editor.syntax"
    private static let customThemeKey = "qmacs.editor.customThemeJSON"
    private static let vaultDirectoryKey = "qmacs.vault.directory"
    private static let legacyOmarchyThemeID = "omarchy-lt"
}

extension WorkspaceStore {
    private func currentVaultDraft() -> VaultLockDraft {
        VaultLockDraft(documents: buffers.filter { $0.location == .vault },
                       savedDocuments: savedBuffers.values.filter { $0.location == .vault },
                       closedIDs: closedVaultBufferIDs, selection: selectedBufferID)
    }

    private func requestDraftCheckpoint(for location: BufferLocation, immediate: Bool = false) {
        guard draftJournal != nil else { return }
        if location == .file { fileCheckpointRequested = true } else { vaultCheckpointRequested = true }
        if immediate {
            queueRequestedCheckpoints()
        } else if draftTimer == nil {
            // Throttle from the first edit. Continuous typing also gets checkpoints.
            draftTimer = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 750_000_000) } catch { return }
                guard let self else { return }
                if self.outstandingDraftWrites == 0 {
                    self.queueRequestedCheckpoints()
                } else {
                    self.draftTimer = nil
                    self.requestDraftCheckpoint(for: location)
                }
            }
        }
    }

    private func enqueueDraftWrite(_ location: BufferLocation, _ operation: @escaping () async throws -> Void) {
        guard let journal = draftJournal else { return }
        let previous = lastDraftWrite
        outstandingDraftWrites += 1
        lastDraftWrite = Task { [weak self] in
            defer { withExtendedLifetime(journal) {} }
            await previous?.value
            do {
                try await operation()
                self?.draftWriteErrors.removeValue(forKey: location)
            } catch {
                self?.draftWriteErrors[location] = "Draft recovery could not be updated: \(error.localizedDescription)"
            }
            self?.checkpointError = self?.draftWriteErrors.values.first
            self?.outstandingDraftWrites -= 1
        }
    }

    private func queueRequestedCheckpoints() {
        draftTimer?.cancel()
        draftTimer = nil
        guard let journal = draftJournal else { return }
        let io = vaultIO
        if fileCheckpointRequested {
            fileCheckpointRequested = false
            let documents = buffers.filter { $0.location == .file && isBufferDirty($0) }.compactMap(LocalDraftRecord.init)
            enqueueDraftWrite(.file) { try await io.writeLocalDrafts(documents, to: journal.filesURL) }
        }
        if vaultCheckpointRequested {
            vaultCheckpointRequested = false
            guard !isLocked, let password = sessionPassword, let metadata = vaultMetadata, let revision = vaultRevision else { return }
            let file = recoveredVaultFile ?? journal.vaultURL
            if hasUnsavedVaultChanges || recoveredVaultFile != nil {
                let draft = currentVaultDraft()
                guard let source = recoveredVaultOrigin ?? vaultDirectoryURL else { return }
                enqueueDraftWrite(.vault) {
                    try await io.writeRecoveryDraft(draft, password: password, metadata: metadata, revision: revision,
                                                    vaultDirectory: source, to: file)
                }
            } else {
                enqueueDraftWrite(.vault) { try await io.removeRecoveryDraft(at: file) }
            }
        }
    }

    /// Wait for both the throttle and any previously queued disk operation.
    func flushDraftRecovery() async {
        queueRequestedCheckpoints()
        await lastDraftWrite?.value
    }

    private func clearSavedVaultCheckpoint() async {
        vaultCheckpointRequested = false
        guard let journal = draftJournal else { return }
        let file = recoveredVaultFile ?? journal.vaultURL
        let io = vaultIO
        recoveredVaultFile = nil
        recoveredVaultOrigin = nil
        enqueueDraftWrite(.vault) { try await io.removeRecoveryDraft(at: file) }
        await lastDraftWrite?.value
    }

    func restoreCrashDraft(_ item: DraftRecoveryItem, password: String = "", code: String = "") async {
        guard let journal = draftJournal, pendingCrashDrafts.contains(item), beginOperation("Recovering drafts…") else { return }
        defer { endOperation() }
        do {
            if item.isVault {
                guard isLocked, !hasLockedDraft else {
                    statusMessage = "Save and lock the current vault before recovering another one."
                    return
                }
                let recovered = try await vaultIO.readRecoveryDraft(at: item.url, password: password, code: code)
                let draft = recovered.draft
                try checkVaultDocumentIDs(draft.documents)
                buffers.append(contentsOf: draft.documents)
                markVaultSaved(draft.savedDocuments)
                closedVaultBufferIDs = draft.closedIDs
                selectedBufferID = draft.documents.first(where: { $0.id == draft.selection })?.id
                    ?? draft.documents.first(where: { !draft.closedIDs.contains($0.id) })?.id ?? selectedBufferID
                vaultMetadata = recovered.metadata
                vaultRevision = recovered.revision
                recoveredVaultFile = item.url
                recoveredVaultOrigin = recovered.vaultDirectory
                sessionPassword = password
                clearCredentialFields()
                regenerateTOTPSecret()
                isLocked = false
                offersVaultRecoveryCopy = true
                statusMessage = "Vault draft recovered. Choose Save Encrypted Copy and Lock to keep it in a new vault."
            } else {
                let records = try await vaultIO.readLocalDrafts(at: item.url)
                // A crash mid-transfer can leave the same ID in two checkpoints.
                // Keep both versions when they differ and coalesce an identical recovered copy.
                var copies: [EditorBuffer] = []
                for record in records {
                    var copy = record.recoveredDocument
                    if let existing = buffers.first(where: { $0.id == copy.id }) {
                        if recoveredFileIDs.contains(existing.id), existing.title == copy.title,
                           existing.body == copy.body, existing.kind == copy.kind,
                           existing.fileEncoding == copy.fileEncoding, existing.hasByteOrderMark == copy.hasByteOrderMark {
                            continue
                        }
                        copy.id = UUID().uuidString
                    }
                    copies.append(copy)
                }
                recoveredFileIDs.formUnion(copies.map(\.id))
                buffers.append(contentsOf: copies)
                if let first = copies.first { selectedBufferID = first.id }
                // Transfer ownership only after the new session has durably saved all recovered copies.
                await flushDraftRecovery()
                let documents = buffers.filter { $0.location == .file && isBufferDirty($0) }.compactMap(LocalDraftRecord.init)
                try await vaultIO.writeLocalDrafts(documents, to: journal.filesURL)
                try DraftJournal.remove(item.url)
                statusMessage = "Recovered \(records.count) unsaved document(s). Use Save As to keep a copy."
            }
            pendingCrashDrafts.removeAll { $0 == item }
        } catch { statusMessage = "Draft recovery failed: \(error.localizedDescription)" }
    }

    func discardCrashDraft(_ item: DraftRecoveryItem) async {
        guard !isBusy, pendingCrashDrafts.contains(item) else { return }
        do {
            try DraftJournal.remove(item.url)
            pendingCrashDrafts.removeAll { $0 == item }
            statusMessage = "Recovery draft discarded"
        } catch { statusMessage = "Could not discard recovery draft: \(error.localizedDescription)" }
    }
}
