import CryptoKit
import Foundation
import Observation

/// One encrypted checkpoint survives an interrupted save or a failed provider write.
struct WorkspaceRecovery: Codable {
    let locationID: String
    let baseDigest: Data?
    let encryptedVault: Data
    // A provider can commit a write even when the response never reaches this device.
    let pendingWriteDigest: Data?
}

struct WorkspaceJournal {
    let file: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        file = base.appendingPathComponent("QmacsRecovery", isDirectory: true).appendingPathComponent("checkpoint")
    }

    func read() throws -> WorkspaceRecovery? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        // The binary plist contains one encrypted vault plus a location and two digests.
        let data = try PrivateFileStorage.read(at: file, maxBytes: FileVaultService.maximumVaultFileBytes + 64 * 1024)
        let record = try PropertyListDecoder().decode(WorkspaceRecovery.self, from: data)
        guard record.encryptedVault.count <= FileVaultService.maximumVaultFileBytes else { throw VaultFormatError.oversizedFile }
        return record
    }

    func store(_ recovery: WorkspaceRecovery) throws {
        let manager = FileManager.default
        var directory = file.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let bytes = try PropertyListEncoder().encode(recovery)
        try bytes.write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    func clear() throws {
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}

@MainActor @Observable
final class MobileWorkspace {
    enum Phase { case loading, unavailable, empty, locked, open }

    private(set) var phase: Phase = .loading
    private(set) var provider: MobileVaultProvider = .iCloud
    private(set) var notes: [EditorBuffer] = []
    private(set) var dirty = false
    private(set) var saving = false
    private(set) var busy = false
    private(set) var obscured = false
    private(set) var message: String?
    private(set) var failure: String?
    private(set) var recovery: WorkspaceRecovery?
    private(set) var copyCandidate: Data?
    private(set) var codePrompt: String?
    private(set) var selectedLocation: String?

    private let storage: MobileVaultStorage
    private let codec: MobileVaultCodec
    private let journal: WorkspaceJournal
    typealias VaultWrite = @Sendable (Data, MobileVaultSnapshot) async throws -> MobileVaultSnapshot
    private let write: VaultWrite
    @ObservationIgnored private var saveWaiter: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var snapshot: MobileVaultSnapshot?
    @ObservationIgnored private var payload: VaultPayload?
    @ObservationIgnored private var lockedDraft: MobileLockDraft?
    @ObservationIgnored private var password = ""
    @ObservationIgnored private var baseDigest: Data?
    @ObservationIgnored private var pendingWriteDigest: Data?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var pauseAutosave = false
    @ObservationIgnored private var unreadableJournal = false

    init(storage: MobileVaultStorage = MobileVaultStorage(), codec: MobileVaultCodec = MobileVaultCodec(), journal: WorkspaceJournal = WorkspaceJournal(), write: VaultWrite? = nil) {
        self.storage = storage
        self.codec = codec
        self.journal = journal
        self.write = write ?? { data, base in try await storage.write(data, replacing: base) }
    }

    var canChangeLocation: Bool { !busy && !saving && !dirty && recovery == nil && !unreadableJournal && !obscured }
    var hasMatchingRecovery: Bool { recovery != nil && recovery?.locationID == selectedLocation }
    var canEdit: Bool { phase == .open && !busy && !obscured }
    var imageSizeMiB: Int? { phase == .open && !obscured ? payload?.metadata.imageSizeMiB : nil }

    static func digest(_ data: Data?) -> Data? {
        data.map { Data(SHA256.hash(data: $0)) }
    }

    func start() async {
        guard phase == .loading, !busy else { return }
        busy = true
        await load()
        busy = false
    }

    private func load() async {
        phase = .loading
        failure = nil
        message = nil
        codePrompt = nil
        snapshot = nil
        selectedLocation = nil
        provider = await storage.provider()
        do {
            recovery = try journal.read()
            unreadableJournal = false
        } catch {
            unreadableJournal = true
            failure = error.localizedDescription
            phase = .unavailable
            return
        }
        do {
            selectedLocation = try await storage.locationID()
            let current = try await storage.read()
            selectedLocation = current.locationID
            snapshot = current
            try reconcileRecovery(with: current)
            if recovery != nil && !hasMatchingRecovery {
                failure = "A recovery copy belongs to a previous location. Export it before opening this vault."
                phase = .unavailable
            } else {
                phase = current.data != nil || hasMatchingRecovery ? .locked : .empty
            }
        } catch {
            phase = hasMatchingRecovery ? .locked : .unavailable
            failure = error.localizedDescription
        }
    }

    func retry() async {
        guard !busy, !obscured, phase != .open else { return }
        busy = true
        await load()
        busy = false
    }

    private func selectLocation(_ action: () async throws -> Void) async -> Bool {
        guard canChangeLocation else { return false }
        let previousCopy = snapshot?.data ?? copyCandidate
        busy = true
        defer { busy = false }
        do {
            try await action()
            clearSession()
            copyCandidate = previousCopy
            await load()
            if phase == .locked { copyCandidate = nil }
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }

    func chooseICloud() async -> Bool {
        await selectLocation { try await self.storage.selectICloud() }
    }

    func choose(_ provider: MobileVaultProvider, url: URL, folder: Bool) async -> Bool {
        await selectLocation { try await self.storage.select(provider, url: url, isDirectory: folder) }
    }

    func gitConfiguration() async -> MobileGitHubConfiguration? { await storage.gitHubConfiguration() }

    func chooseGit(_ config: MobileGitHubConfiguration, token: String) async -> Bool {
        await selectLocation {
            if !token.isEmpty { try MobileGitHubCredentials.setToken(token, for: config) }
            try await self.storage.selectGitHub(config)
        }
    }

    func usePreviousVault() async {
        guard phase == .empty, !busy, let source = copyCandidate, let snapshot else { return }
        busy = true
        defer { busy = false }
        do {
            self.snapshot = try await write(source, snapshot)
            copyCandidate = nil
            failure = nil
            message = "Encrypted vault copied."
            phase = .locked
        } catch { failure = error.localizedDescription }
    }

    func createVault(password: String, imageSizeMiB: Int) async {
        guard phase == .empty else { return }
        await openVault(password: password, code: "", newImageSizeMiB: imageSizeMiB)
    }

    func unlock(password: String, code: String) async {
        guard phase == .locked else { return }
        if let lockedDraft {
            await resumeProtectedEdits(lockedDraft, password: password, code: code)
            return
        }
        await openVault(password: password, code: code, newImageSizeMiB: nil)
    }

    private func openVault(password: String, code: String, newImageSizeMiB: Int?) async {
        guard !busy, !suspended else { return }
        let openingGeneration = generation
        busy = true
        failure = nil
        defer { busy = false }
        do {
            let opened: VaultPayload
            if let newImageSizeMiB {
                guard let empty = snapshot, empty.data == nil else { return }
                opened = try await codec.create(password: password, imageSizeMiB: newImageSizeMiB)
                let encrypted = try await codec.seal(opened, password: password)
                guard generation == openingGeneration, !suspended else { return }
                snapshot = try await write(encrypted, empty)
                // A background transition may complete while the provider finishes creating the vault.
                phase = .locked
            } else {
                let latest: MobileVaultSnapshot?
                do { latest = try await storage.read() }
                catch {
                    guard hasMatchingRecovery else { throw error }
                    latest = nil
                }
                if let latest {
                    guard selectedLocation == latest.locationID else {
                        throw WorkspaceIssue.changedLocation
                    }
                    snapshot = latest
                    try reconcileRecovery(with: latest)
                }
                guard let bytes = recovery?.encryptedVault ?? latest?.data else {
                    throw WorkspaceIssue.missingVault
                }
                opened = try await codec.open(bytes, password: password, code: code)
            }
            guard !suspended, generation == openingGeneration else { return }
            self.password = password
            payload = opened
            notes = opened.buffers
            dirty = recovery != nil
            baseDigest = recovery != nil ? recovery?.baseDigest : Self.digest(snapshot?.data)
            pendingWriteDigest = recovery?.pendingWriteDigest
            pauseAutosave = recovery != nil
            codePrompt = nil
            phase = .open
            obscured = false
            copyCandidate = nil
            message = dirty ? "Recovered local edits. Save to sync them." : nil
            if dirty && snapshot.map({ Self.digest($0.data) != baseDigest }) == true {
                failure = WorkspaceIssue.conflict.localizedDescription
            }
        } catch VaultMFAAccessError.codeRequired(let prompt) {
            codePrompt = prompt
        } catch { failure = error.localizedDescription }
    }

    func addNote() -> String? {
        guard canEdit else { return nil }
        let note = EditorBuffer(title: "Untitled", body: "", kind: .note, location: .vault)
        notes.append(note)
        edited()
        return note.id
    }

    func edit(_ id: String, title: String? = nil, body: String? = nil) {
        guard canEdit, let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if let title { notes[index].title = title }
        if let body { notes[index].body = body }
        notes[index].updatedAt = .now
        edited()
    }

    private func edited() {
        revision += 1
        dirty = true
        message = nil
        scheduleSave()
    }

    private func scheduleSave() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, self.canEdit else { return }
            // Separate the active write from the cancellable typing debounce.
            Task {
                if self.pauseAutosave { await self.retainLocalChanges() }
                else { await self.save() }
            }
        }
    }

    private func encryptedEdits() async throws -> Data {
        guard var current = payload else { throw WorkspaceIssue.locked }
        current.buffers = notes
        return try await codec.seal(current, password: password)
    }

    private func checkpoint(_ data: Data, locationID: String, base: Data?, pending: Data? = nil) throws {
        let next = WorkspaceRecovery(locationID: locationID, baseDigest: base, encryptedVault: data, pendingWriteDigest: pending)
        try journal.store(next)
        recovery = next
    }

    private func reconcileRecovery(with current: MobileVaultSnapshot) throws {
        guard let recovery, recovery.locationID == current.locationID else { return }
        if recovery.encryptedVault == current.data {
            try journal.clear()
            self.recovery = nil
        } else if let pending = recovery.pendingWriteDigest, Self.digest(current.data) == pending {
            try checkpoint(recovery.encryptedVault, locationID: current.locationID, base: pending)
        }
    }

    private func retainLocalChanges() async {
        guard canEdit, dirty, !saving, let location = selectedLocation else { return }
        let ticket = generation
        let editNumber = revision
        do {
            let bytes = try await encryptedEdits()
            guard ticket == generation && revision == editNumber && dirty && !saving && !obscured else { return }
            try checkpoint(bytes, locationID: location, base: baseDigest, pending: pendingWriteDigest)
        } catch { if ticket == generation { failure = error.localizedDescription } }
    }

    func save() async {
        guard canEdit, !saving, dirty, let location = selectedLocation else { return }
        saving = true
        let ticket = generation
        let editNumber = revision
        defer {
            saving = false
            let waiter = saveWaiter
            saveWaiter = nil
            waiter?.resume()
        }
        do {
            let data = try await encryptedEdits()
            guard ticket == generation, !obscured else { return }
            let current: MobileVaultSnapshot
            if pendingWriteDigest == nil, let snapshot { current = snapshot }
            else {
                try checkpoint(data, locationID: location, base: baseDigest, pending: pendingWriteDigest)
                current = try await storage.read()
            }
            guard current.locationID == location else { throw WorkspaceIssue.changedLocation }
            let currentDigest = Self.digest(current.data)
            if let pendingWriteDigest, currentDigest == pendingWriteDigest {
                baseDigest = currentDigest
                snapshot = current
            }
            guard currentDigest == baseDigest else {
                try checkpoint(data, locationID: location, base: baseDigest, pending: pendingWriteDigest)
                throw WorkspaceIssue.conflict
            }
            pendingWriteDigest = Self.digest(data)
            try checkpoint(data, locationID: location, base: baseDigest, pending: pendingWriteDigest)
            let updated = try await write(data, current)
            guard ticket == generation else { return }
            snapshot = updated
            baseDigest = pendingWriteDigest
            pendingWriteDigest = nil
            pauseAutosave = false
            if revision == editNumber {
                try journal.clear()
                recovery = nil
                dirty = false
            } else if !obscured {
                scheduleSave()
            }
            failure = nil
            message = dirty ? nil : "Saved"
        } catch VaultFormatError.imageFull {
            guard ticket == generation else { return }
            // No provider write was attempted. Normal autosave can retry as soon as the edits fit.
            if revision != editNumber && !obscured { scheduleSave() }
            failure = "The vault is full. Shorten your notes and save again. The last saved image is unchanged."
            message = nil
        } catch {
            guard ticket == generation else { return }
            pauseAutosave = true
            if revision != editNumber && !obscured { scheduleSave() }
            failure = error.localizedDescription
            message = nil
        }
    }

    func refresh() async {
        guard canEdit, !dirty, !saving, let original = snapshot else { return }
        busy = true
        let ticket = generation
        defer { if generation == ticket { busy = false } }
        do {
            let latest = try await storage.read()
            guard generation == ticket, !obscured else { return }
            if latest.locationID != original.locationID || latest.data != original.data {
                clearSession()
                busy = true
                await load()
                busy = false
                message = "Vault changed. Unlock to read the current version."
            } else {
                message = "Up to date"
                failure = nil
            }
        } catch { if generation == ticket { failure = error.localizedDescription } }
    }

    func background() async {
        suspended = true
        if phase == .open && !obscured {
            await lock()
        } else if !saving {
            generation = UUID()
            codePrompt = nil
        }
    }

    func foreground() { suspended = false }

    func lock() async {
        guard phase == .open, !obscured else { return }
        obscured = true
        debounce?.cancel()
        busy = true
        do {
            if saving {
                // Seal any newer edits before waiting for a provider that might be suspended.
                if dirty, let location = selectedLocation {
                    let bytes = try await encryptedEdits()
                    if dirty { try checkpoint(bytes, locationID: location, base: baseDigest, pending: pendingWriteDigest) }
                }
                // The in-flight response establishes the base for the final checkpoint.
                if saving { await withCheckedContinuation { saveWaiter = $0 } }
            }
            if dirty, let location = selectedLocation {
                let data = try await encryptedEdits()
                try checkpoint(data, locationID: location, base: baseDigest, pending: pendingWriteDigest)
            }
            clearSession()
            phase = .locked
            busy = false
            obscured = false
            message = recovery == nil ? nil : "Local edits are protected on this device."
        } catch VaultFormatError.imageFull {
            await protectUnsavedEdits()
            busy = false
            failure = "The vault is full. Your latest edits are only in memory. Unlock, shorten your notes and save before quitting."
        } catch {
            await protectUnsavedEdits()
            busy = false
            failure = "The recovery copy could not be saved. Unlock to recover your edits. \(error.localizedDescription)"
        }
    }

    private func protectUnsavedEdits() async {
        guard var current = payload else { return }
        current.buffers = notes
        let sessionPassword = password
        notes = []
        password = ""
        payload = nil
        lockedDraft = await codec.protectDraft(current, password: sessionPassword)
        phase = .locked
    }

    private func resumeProtectedEdits(_ lockedDraft: MobileLockDraft, password: String, code: String) async {
        guard obscured, !suspended, !busy else { return }
        let ticket = generation
        busy = true
        defer { busy = false }
        do {
            let opened = try await codec.unlockDraft(lockedDraft, password: password, code: code)
            guard !suspended, ticket == generation else { return }
            self.password = password
            payload = opened
            notes = opened.buffers
            self.lockedDraft = nil
            obscured = false
            phase = .open
            codePrompt = nil
            failure = nil
        } catch VaultMFAAccessError.codeRequired(let prompt) { codePrompt = prompt }
        catch { failure = error.localizedDescription }
    }

    func exportBytes() async throws -> Data {
        if phase == .open && !obscured { return try await encryptedEdits() }
        if let recovery { return recovery.encryptedVault }
        throw WorkspaceIssue.locked
    }

    func discardAndReload() async {
        guard !saving, !busy, !obscured else { return }
        do {
            try journal.clear()
            recovery = nil
            clearSession()
            busy = true
            await load()
            busy = false
        } catch { failure = error.localizedDescription }
    }

    private func clearSession() {
        debounce?.cancel()
        generation = UUID()
        obscured = false
        notes = []
        payload = nil
        lockedDraft = nil
        password = ""
        dirty = false
        saving = false
        revision = 0
        baseDigest = nil
        pendingWriteDigest = nil
        pauseAutosave = false
        codePrompt = nil
    }
}

enum WorkspaceIssue: LocalizedError {
    case conflict, missingVault, locked, changedLocation
    var errorDescription: String? {
        switch self {
        case .conflict: "The stored vault has changed. Export your edits as an encrypted copy before reloading."
        case .missingVault: "The vault is no longer at this location. Reload the location before continuing."
        case .locked: "Unlock the vault to continue."
        case .changedLocation: "The selected storage account has changed. Reload the location before continuing."
        }
    }
}
