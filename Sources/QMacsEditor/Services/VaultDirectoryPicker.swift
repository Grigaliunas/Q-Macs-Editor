import AppKit
import Foundation

enum VaultDirectoryPicker {
    @MainActor
    static func chooseDirectory(startingAt directory: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose Qmacs Vault Folder"
        panel.prompt = "Use Folder"
        panel.message = "Qmacs will store the encrypted vault.qmacs file in this folder."
        panel.directoryURL = directory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true

        return panel.runModal() == .OK ? panel.url : nil
    }
}
