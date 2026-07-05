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
        }
    }
}

@Observable
final class WorkspaceStore {
    var buffers: [EditorBuffer]
    var selectedBufferID: EditorBuffer.ID?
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
    var rqmodValidation: RqmodValidation = .empty
    var showInspector = true
    var showPreview = false
    var cryptoManifest: CryptoManifest = .unavailable
    var coreVersion = "Unavailable"
    var newFileKind: BufferKind = .note
    var newVaultBufferKind: BufferKind = .note
    var selectedThemeID = EditorTheme.qMacs.id {
        didSet {
            UserDefaults.standard.set(selectedThemeID, forKey: Self.themePreferenceKey)
        }
    }
    var selectedSyntaxID = SyntaxProfile.automatic.id {
        didSet {
            UserDefaults.standard.set(selectedSyntaxID, forKey: Self.syntaxPreferenceKey)
        }
    }
    var customThemeJSON = EditorTheme.customTemplate {
        didSet {
            UserDefaults.standard.set(customThemeJSON, forKey: Self.customThemeKey)
        }
    }
    var customTheme: EditorTheme?
    var vaultDirectoryPath = FileVaultService.defaultDirectoryURL.path {
        didSet {
            UserDefaults.standard.set(vaultDirectoryPath, forKey: Self.vaultDirectoryKey)
        }
    }
    var vaultMetadata: VaultMetadata?

    private let vaultService = FileVaultService()
    static let lockedVaultSelectionID = "__qmacs_locked_vault__"

    init() {
        self.buffers = Self.seedBuffers()
        self.selectedBufferID = buffers.first?.id
        self.vaultDirectoryPath = UserDefaults.standard.string(forKey: Self.vaultDirectoryKey)
            ?? FileVaultService.defaultDirectoryURL.path
        let savedThemeID = UserDefaults.standard.string(forKey: Self.themePreferenceKey)
        self.selectedThemeID = savedThemeID == Self.legacyOmarchyThemeID
            ? EditorTheme.qMacs.id
            : savedThemeID ?? EditorTheme.qMacs.id
        self.selectedSyntaxID = UserDefaults.standard.string(forKey: Self.syntaxPreferenceKey) ?? SyntaxProfile.automatic.id
        let savedCustomThemeJSON = UserDefaults.standard.string(forKey: Self.customThemeKey)
        self.customThemeJSON = savedCustomThemeJSON ?? EditorTheme.customTemplate
        if savedCustomThemeJSON != nil {
            applyCustomThemeJSON(announce: false, activate: false)
        }
        if !availableThemes.contains(where: { $0.id == selectedThemeID }) {
            selectedThemeID = EditorTheme.qMacs.id
        }
        if !availableSyntaxes.contains(where: { $0.id == selectedSyntaxID }) {
            selectedSyntaxID = SyntaxProfile.automatic.id
        }
        regenerateTOTPSecret()
        refreshCoreStatus()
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
        let locationBuffers = buffers.filter { $0.location == location }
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

    var vaultPath: String {
        vaultService.vaultURL(in: vaultDirectoryURL).path
    }

    var vaultDirectoryDisplayPath: String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        if vaultDirectoryPath == homePath {
            return "~"
        }
        if vaultDirectoryPath.hasPrefix(homePath + "/") {
            return "~" + vaultDirectoryPath.dropFirst(homePath.count)
        }
        return vaultDirectoryPath
    }

    var vaultDirectoryURL: URL {
        URL(fileURLWithPath: vaultDirectoryPath, isDirectory: true)
    }

    var vaultExists: Bool {
        vaultService.exists(in: vaultDirectoryURL)
    }

    var vaultPasswordStorageSummary: String {
        displayedVaultMetadata?.passwordStorage ?? "encrypted verifier in vault.qmacs"
    }

    var displayedVaultMetadata: VaultMetadata? {
        vaultMetadata ?? vaultService.readMetadata(directory: vaultDirectoryURL)
    }

    var vaultMFASummary: String {
        guard let metadata = displayedVaultMetadata, metadata.mfa.isEnabled else {
            return "Disabled"
        }
        return metadata.mfa.method.title
    }

    var vaultRequiresMFA: Bool {
        displayedVaultMetadata?.mfa.isEnabled ?? false
    }

    var mfaUnlockPrompt: String {
        switch displayedVaultMetadata?.mfa.method {
        case .some(.totp):
            "TOTP Code"
        case .some(.securityKey):
            "Security Key Code"
        case .some(VaultMFAMethod.none), nil:
            "MFA Code"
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
            return vaultExists ? "Enter master password" : "Create a vault"
        }
        return "\(filteredVaultBuffers.count) encrypted buffers"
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
        return "\(selectedBuffer.kind.title) \(selectedBuffer.kind.fileExtensionLabel)"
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

    func toggleLock() {
        if isLocked {
            unlock()
        } else {
            lock()
        }
    }

    func unlock() {
        guard !masterPassword.isEmpty else {
            statusMessage = "Master password required"
            return
        }

        guard vaultExists else {
            statusMessage = "No vault at \(vaultDirectoryDisplayPath)"
            return
        }

        do {
            let loadedVault = try vaultService.load(
                password: masterPassword,
                mfaCode: mfaCode,
                directory: vaultDirectoryURL
            )
            buffers.removeAll { $0.location == .vault }
            buffers.append(contentsOf: loadedVault.buffers)
            vaultMetadata = loadedVault.metadata
            isLocked = false
            selectedBufferID = loadedVault.buffers.first?.id ?? buffers.first(where: { $0.location == .file })?.id
            if vaultMetadata == nil {
                vaultMetadata = try saveVaultBuffers()
                statusMessage = "Vault unlocked and upgraded"
            } else {
                statusMessage = "Vault unlocked"
            }
            mfaCode.removeAll(keepingCapacity: false)
        } catch {
            buffers.removeAll { $0.location == .vault }
            vaultMetadata = nil
            isLocked = true
            statusMessage = "Unlock failed: \(error.localizedDescription)"
        }
    }

    func lock() {
        let selectedWasVault = selectedBuffer?.location == .vault
        if !isLocked {
            do {
                try saveVaultBuffers()
            } catch {
                statusMessage = "Lock blocked: \(error.localizedDescription)"
                return
            }
        }
        masterPassword.removeAll(keepingCapacity: false)
        newMasterPassword.removeAll(keepingCapacity: false)
        confirmNewMasterPassword.removeAll(keepingCapacity: false)
        mfaCode.removeAll(keepingCapacity: false)
        securityKeySetupCode.removeAll(keepingCapacity: false)
        buffers.removeAll { $0.location == .vault }
        isLocked = true
        lispOutput.removeAll(keepingCapacity: false)
        if selectedBufferID == Self.lockedVaultSelectionID || selectedWasVault {
            selectedBufferID = buffers.first(where: { $0.location == .file })?.id
        }
        statusMessage = "Vault locked"
    }

    func createBuffer(kind: BufferKind = .note, location: BufferLocation = .file) {
        guard location == .file || !isLocked else {
            statusMessage = "Unlock vault first"
            selectedBufferID = Self.lockedVaultSelectionID
            return
        }

        let buffer = EditorBuffer(
            title: kind.defaultTitle,
            body: defaultBody(for: kind),
            kind: kind,
            location: location,
            tags: kind.defaultTags
        )
        buffers.insert(buffer, at: 0)
        selectedBufferID = buffer.id
        statusMessage = location == .vault
            ? "\(kind.title) vault buffer created"
            : "\(kind.title) file created"
    }

    func createVaultBuffer(kind: BufferKind = .note) {
        createBuffer(kind: kind, location: .vault)
    }

    @MainActor
    func openTextFiles() {
        let urls = BufferFileService.chooseTextFiles()
        guard !urls.isEmpty else {
            return
        }

        do {
            let openedBuffers = try urls.map(BufferFileService.readBuffer)
            buffers.insert(contentsOf: openedBuffers, at: 0)
            selectedBufferID = openedBuffers.first?.id
            statusMessage = openedBuffers.count == 1 ? "File opened" : "\(openedBuffers.count) files opened"
        } catch {
            statusMessage = "Open file failed: \(error.localizedDescription)"
        }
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
            try BufferFileService.write(selectedBuffer, to: URL(fileURLWithPath: sourcePath))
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
            directoryURL: currentDirectory
        ) else {
            return
        }

        do {
            var savedBuffer = selectedBuffer
            savedBuffer.kind = selection.kind
            try BufferFileService.write(savedBuffer, to: selection.url)
            mutateSelectedBuffer { buffer in
                buffer.kind = selection.kind
                buffer.tags = Self.tagsForSavedFile(kind: selection.kind, url: selection.url)
                buffer.sourcePath = selection.url.path
                buffer.title = selection.url.lastPathComponent
            }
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
            directoryURL: oldURL?.deletingLastPathComponent(),
            title: "Rename or Move File",
            message: "Choose a new file name and folder for the selected local file.",
            prompt: "Save"
        ) else {
            return
        }

        do {
            var savedBuffer = selectedBuffer
            savedBuffer.kind = selection.kind
            try BufferFileService.write(savedBuffer, to: selection.url)
            if let oldURL, oldURL.path != selection.url.path, FileManager.default.fileExists(atPath: oldURL.path) {
                try? FileManager.default.trashItem(at: oldURL, resultingItemURL: nil)
            }
            mutateSelectedBuffer { buffer in
                buffer.kind = selection.kind
                buffer.tags = Self.tagsForSavedFile(kind: selection.kind, url: selection.url)
                buffer.sourcePath = selection.url.path
                buffer.title = selection.url.lastPathComponent
            }
            statusMessage = "File renamed to \(selection.url.lastPathComponent) (\(selection.kind.title))"
        } catch {
            statusMessage = "Rename file failed: \(error.localizedDescription)"
        }
    }

    func createVault() {
        guard !masterPassword.isEmpty else {
            statusMessage = "Master password required"
            return
        }

        do {
            try requireStrongPassword(masterPassword)
        } catch {
            statusMessage = error.localizedDescription
            return
        }

        guard !vaultExists else {
            statusMessage = "Vault already exists"
            return
        }

        let initialBuffer = EditorBuffer(
            title: "Vault Welcome",
            body: """
            # Vault Welcome

            This buffer is encrypted inside vault.qmacs.
            Lock the vault to remove vault buffers from memory.
            Unlock it again with the master password.
            """,
            kind: .note,
            location: .vault,
            tags: ["vault", "encrypted"]
        )

        do {
            let initialMetadata = try createVaultMetadata(password: masterPassword)
            let savedMetadata = try vaultService.save(
                buffers: [initialBuffer],
                password: masterPassword,
                directory: vaultDirectoryURL,
                metadata: initialMetadata
            )
            buffers.removeAll { $0.location == .vault }
            buffers.append(initialBuffer)
            vaultMetadata = savedMetadata
            isLocked = false
            selectedBufferID = initialBuffer.id
            statusMessage = "Vault created"
        } catch {
            statusMessage = "Create vault failed: \(error.localizedDescription)"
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
        guard let directory = VaultDirectoryPicker.chooseDirectory(startingAt: vaultDirectoryURL) else {
            return
        }

        if !isLocked {
            lock()
            guard isLocked else {
                return
            }
        }
        vaultDirectoryPath = directory.path
        selectedBufferID = Self.lockedVaultSelectionID
        statusMessage = "Vault folder selected"
    }

    func resetVaultDirectory() {
        if !isLocked {
            lock()
            guard isLocked else {
                return
            }
        }
        vaultDirectoryPath = FileVaultService.defaultDirectoryURL.path
        selectedBufferID = Self.lockedVaultSelectionID
        statusMessage = "Vault folder reset"
    }

    func duplicateSelectedBuffer() {
        guard let selectedBuffer else {
            return
        }

        var duplicate = selectedBuffer
        duplicate.id = UUID().uuidString
        duplicate.title = "\(selectedBuffer.title) Copy"
        duplicate.updatedAt = .now
        duplicate.sourcePath = nil
        buffers.insert(duplicate, at: 0)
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
            deleteSelectedBuffer()
            return
        }

        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: sourcePath), resultingItemURL: nil)
            buffers.removeAll { $0.id == selectedBufferID }
            self.selectedBufferID = buffers.first(where: { $0.location == .file })?.id ?? buffers.first?.id
            statusMessage = "File moved to Trash"
        } catch {
            statusMessage = "Delete file failed: \(error.localizedDescription)"
        }
    }

    func deleteSelectedBuffer() {
        guard let selectedBufferID, let selectedBuffer else {
            return
        }

        let deletedLocation = selectedBuffer.location
        buffers.removeAll { $0.id == selectedBufferID }
        self.selectedBufferID = buffers.first(where: { $0.location == deletedLocation })?.id ?? buffers.first?.id

        if deletedLocation == .vault, !isLocked {
            do {
                vaultMetadata = try saveVaultBuffers()
                statusMessage = "Vault buffer deleted"
            } catch {
                statusMessage = "Delete saved locally, vault save failed: \(error.localizedDescription)"
            }
        } else {
            statusMessage = "Buffer deleted"
        }
    }

    func updateSelectedTitle(_ title: String) {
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
        mutateSelectedBuffer { buffer in
            buffer.kind = kind
        }
    }

    func updateSelectedTags(_ tags: [String]) {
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
        do {
            try changeVaultMasterPassword()
            statusMessage = "Master password changed"
        } catch {
            statusMessage = "Password change failed: \(error.localizedDescription)"
        }
    }

    func configureMFA() {
        do {
            guard !isLocked else {
                throw VaultError.unlockRequired
            }
            guard !masterPassword.isEmpty else {
                throw VaultError.masterPasswordRequired
            }
            let currentMetadata: VaultMetadata
            if let vaultMetadata {
                currentMetadata = vaultMetadata
            } else {
                currentMetadata = VaultMetadata.create(
                    passwordVerifier: try QMacsCoreBridge.createPasswordVerifier(password: masterPassword)
                )
            }
            let nextMFA = try createMFAConfiguration(password: masterPassword)
            vaultMetadata = try vaultService.save(
                buffers: buffers.filter { $0.location == .vault },
                password: masterPassword,
                directory: vaultDirectoryURL,
                metadata: currentMetadata.updatingMFA(nextMFA)
            )
            mfaCode.removeAll(keepingCapacity: false)
            securityKeySetupCode.removeAll(keepingCapacity: false)
            if selectedMFAMethod == .totp {
                regenerateTOTPSecret()
            }
            statusMessage = nextMFA.isEnabled ? "MFA configured" : "MFA disabled"
        } catch {
            statusMessage = "MFA setup failed: \(error.localizedDescription)"
        }
    }

    func saveEncryptedSnapshot() {
        guard let selectedBuffer else {
            return
        }

        guard !masterPassword.isEmpty else {
            statusMessage = "Master password required"
            return
        }

        do {
            let envelope = try QMacsCoreBridge.encrypt(
                plaintext: selectedBuffer.body,
                password: masterPassword
            )
            mutateSelectedBuffer { buffer in
                buffer.encryptedSnapshot = envelope
            }
            statusMessage = "Encrypted snapshot saved"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func restoreEncryptedSnapshot() {
        guard let snapshot = selectedBuffer?.encryptedSnapshot else {
            statusMessage = "No snapshot"
            return
        }

        guard !masterPassword.isEmpty else {
            statusMessage = "Master password required"
            return
        }

        do {
            let plaintext = try QMacsCoreBridge.decrypt(envelope: snapshot, password: masterPassword)
            mutateSelectedBuffer { buffer in
                buffer.body = plaintext
            }
            statusMessage = "Snapshot restored"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func saveEncryptedVault() {
        guard !isLocked else {
            statusMessage = "Unlock vault first"
            return
        }

        do {
            vaultMetadata = try saveVaultBuffers()
            statusMessage = "Vault saved"
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func loadEncryptedVault() {
        unlock()
    }

    func runLisp() {
        do {
            let context = LispContext(
                buffers: buffers.map {
                    LispContextBuffer(title: $0.title, text: $0.body, tags: $0.tags)
                }
            )
            let encoder = JSONEncoder()
            let data = try encoder.encode(context)
            guard let contextJSON = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileWriteUnknown)
            }

            lispOutput = try QMacsCoreBridge.evalLisp(script: lispScript, contextJSON: contextJSON)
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
        guard let index = buffers.firstIndex(where: { $0.id == selectedBufferID }) else {
            return
        }
        update(&buffers[index])
        buffers[index].updatedAt = .now
    }

    @discardableResult
    private func saveVaultBuffers() throws -> VaultMetadata {
        guard !masterPassword.isEmpty else {
            throw VaultError.masterPasswordRequired
        }

        return try vaultService.save(
            buffers: buffers.filter { $0.location == .vault },
            password: masterPassword,
            directory: vaultDirectoryURL,
            metadata: vaultMetadata
        )
    }

    private func changeVaultMasterPassword() throws {
        guard !isLocked else {
            throw VaultError.unlockRequired
        }
        guard !masterPassword.isEmpty else {
            throw VaultError.masterPasswordRequired
        }
        guard !newMasterPassword.isEmpty else {
            throw VaultError.newPasswordRequired
        }
        try requireStrongPassword(newMasterPassword)
        guard newMasterPassword == confirmNewMasterPassword else {
            throw VaultError.newPasswordMismatch
        }

        if let vaultMetadata {
            try QMacsCoreBridge.verifyPassword(
                verifier: vaultMetadata.passwordVerifier,
                password: masterPassword
            )
        }

        let nextVerifier = try QMacsCoreBridge.createPasswordVerifier(password: newMasterPassword)
        let nextMFA = try rewrapMFAForPasswordChange(
            vaultMetadata?.mfa ?? .none,
            oldPassword: masterPassword,
            newPassword: newMasterPassword
        )
        let nextMetadata = (vaultMetadata ?? VaultMetadata.create(passwordVerifier: nextVerifier))
            .rotating(to: nextVerifier, mfa: nextMFA)

        vaultMetadata = try vaultService.save(
            buffers: buffers.filter { $0.location == .vault },
            password: newMasterPassword,
            directory: vaultDirectoryURL,
            metadata: nextMetadata
        )
        masterPassword = newMasterPassword
        newMasterPassword.removeAll(keepingCapacity: false)
        confirmNewMasterPassword.removeAll(keepingCapacity: false)
    }

    private func requireStrongPassword(_ password: String) throws {
        let strength = PasswordStrength.evaluate(password)
        guard strength.isStrong else {
            throw VaultError.weakPassword(strength.summary)
        }
    }

    private func createVaultMetadata(password: String) throws -> VaultMetadata {
        let passwordVerifier = try QMacsCoreBridge.createPasswordVerifier(password: password)
        let mfa = try createMFAConfiguration(password: password)
        return VaultMetadata.create(passwordVerifier: passwordVerifier, mfa: mfa)
    }

    private func createMFAConfiguration(password: String) throws -> VaultMFAConfiguration {
        switch selectedMFAMethod {
        case .none:
            return .none
        case .totp:
            let code = mfaCode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !code.isEmpty else {
                throw VaultError.totpSetupCodeRequired
            }
            guard TOTP.validate(code: code, secret: totpSetupSecret) else {
                throw VaultError.invalidTOTPCode
            }
            let envelope = try QMacsCoreBridge.encryptMFASecret(totpSetupSecret, password: password)
            return .totp(secretEnvelope: envelope)
        case .securityKey:
            let keyCode = securityKeySetupCode.trimmingCharacters(in: .whitespacesAndNewlines)
            guard keyCode.count >= 16 else {
                throw VaultError.securityKeyRequired
            }
            let verifier = try QMacsCoreBridge.createPasswordVerifier(password: keyCode)
            return .securityKey(verifier: verifier)
        }
    }

    private func rewrapMFAForPasswordChange(
        _ mfa: VaultMFAConfiguration,
        oldPassword: String,
        newPassword: String
    ) throws -> VaultMFAConfiguration {
        switch mfa.method {
        case .none, .securityKey:
            return mfa
        case .totp:
            guard let envelope = mfa.totpSecretEnvelope else {
                throw VaultMFAAccessError.missingSecret
            }
            let secret = try QMacsCoreBridge.decryptMFASecret(envelope: envelope, password: oldPassword)
            let nextEnvelope = try QMacsCoreBridge.encryptMFASecret(secret, password: newPassword)
            var next = mfa
            next.updatedAt = .now
            next.totpSecretEnvelope = nextEnvelope
            return next
        }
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
            """
            (list-titles)
            (word-count)
            """
        case .rqmod:
            Self.rqmodTemplate
        case .terminal:
            """
            # Terminal Log

            $
            """
        }
    }

    private static func tagsForSavedFile(kind: BufferKind, url: URL) -> [String] {
        var tags = ["file", kind.rawValue]
        let fileExtension = url.pathExtension.lowercased()
        if !fileExtension.isEmpty {
            tags.append(fileExtension)
        }
        return tags
    }

    private static func seedBuffers() -> [EditorBuffer] {
        [
            EditorBuffer(
                title: "Mobilization Readiness",
                body: """
                # Mobilization Readiness

                - Keep local copies of operational notes.
                - Prefer offline workflows during communications loss.
                - Treat sync as opaque ciphertext transport only.
                """,
                kind: .note,
                tags: ["ops", "offline"]
            ),
            EditorBuffer(
                title: "Crypto Dashboard",
                body: """
                # Cryptographic Posture

                Symmetric encryption and KDF paths are active in the Rust core.
                PQC exchange and signature gates are represented as enforced architecture surfaces.
                """,
                kind: .dashboard,
                tags: ["pqc", "security"]
            ),
            EditorBuffer(
                title: "Lisp Scratch",
                body: """
                (list-titles)
                (find-tag "pqc")
                (word-count)
                """,
                kind: .lisp,
                tags: ["automation", "lisp"]
            ),
            EditorBuffer(
                title: "RQmod Draft",
                body: Self.rqmodTemplate,
                kind: .rqmod,
                location: .file,
                tags: ["rqmod", "draft", "audit"]
            )
        ]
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
