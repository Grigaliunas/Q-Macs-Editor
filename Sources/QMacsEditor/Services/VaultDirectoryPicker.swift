import AppKit
import Foundation

enum VaultDirectoryPicker {
    @MainActor
    static func chooseRecoveryDestination() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Save Encrypted Copy and Lock"
        panel.prompt = "Save Copy and Lock"
        panel.message = "Qmacs will create a new vault folder here with your current documents and unlock settings, then lock this session."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    static func chooseDirectory(startingAt directory: URL, forFiles: Bool = false) -> URL? {
        let panel = NSOpenPanel()
        panel.title = forFiles ? "Choose Default File Folder" : "Choose Qmacs Vault Folder"
        panel.prompt = "Use Folder"
        panel.message = forFiles
            ? "New files will use this folder in the Save dialog. Files remain separate from the encrypted vault."
            : "Qmacs will store the encrypted vault.qmacs file in this folder."
        panel.directoryURL = directory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true

        return panel.runModal() == .OK ? panel.url : nil
    }
}
