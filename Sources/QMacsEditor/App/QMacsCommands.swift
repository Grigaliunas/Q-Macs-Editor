import SwiftUI

struct QMacsCommands: Commands {
    let store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Link("Qmacs Editor Support", destination: URL(string: "https://q-macs-editor.vercel.app/support.html")!)
            Link("Privacy Policy", destination: URL(string: "https://q-macs-editor.vercel.app/privacy.html")!)
        }

        CommandGroup(after: .windowList) {
            Button("Qmacs Editor Window") {
                openWindow(id: "main")
            }
            .keyboardShortcut("0", modifiers: [.command])
        }

        CommandGroup(replacing: .newItem) {
            Menu("New File") {
                Button("Markdown") {
                    store.createBuffer(kind: .note)
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("Dashboard") {
                    store.createBuffer(kind: .dashboard)
                }

                Button("Lisp") {
                    store.createBuffer(kind: .lisp)
                }

                Button("RQmod") {
                    store.createBuffer(kind: .rqmod)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Button("Terminal") {
                    store.createBuffer(kind: .terminal)
                }
            }
        }

        CommandGroup(after: .newItem) {
            Button("Open...") {
                store.openTextFiles()
            }
            .keyboardShortcut("o", modifiers: [.command])
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                store.saveSelectedBuffer()
            }
            .keyboardShortcut("s", modifiers: [.command])
            .disabled(store.selectedBuffer == nil)

            Button("Save As...") {
                store.saveSelectedBufferAs()
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
            .disabled(store.selectedBuffer?.location != .file)

            Button("Rename / Move File...") {
                store.renameOrMoveSelectedFile()
            }
            .disabled(store.selectedBuffer?.location != .file)

            Divider()

            Button("Close Document") {
                store.closeSelectedBuffer()
            }
            .keyboardShortcut("w", modifiers: [.command])
            .disabled(store.selectedBuffer == nil)

            Button("Move File to Trash") {
                store.moveSelectedFileToTrash()
            }
            .disabled(!store.selectedBufferHasSourceFile)
        }

        CommandMenu("Qmacs") {
            Button("New Vault Note") {
                store.createVaultBuffer(kind: .note)
            }
            .disabled(store.isLocked)

            Button("New Vault Dashboard") {
                store.createVaultBuffer(kind: .dashboard)
            }
            .disabled(store.isLocked)

            Button("New Vault Lisp") {
                store.createVaultBuffer(kind: .lisp)
            }
            .disabled(store.isLocked)

            Button("New Vault RQmod") {
                store.createVaultBuffer(kind: .rqmod)
            }
            .disabled(store.isLocked)

            Button("New Vault Terminal") {
                store.createVaultBuffer(kind: .terminal)
            }
            .disabled(store.isLocked)

            Button("Save Encrypted Vault") {
                store.saveEncryptedVault()
            }
            .disabled(store.isLocked)

            Button("Unlock Encrypted Vault") {
                openWindow(id: "main")
                store.unlock()
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(store.isBusy || !store.isLocked || !store.canUnlockVault)

            Button("Create Encrypted Vault…") {
                openWindow(id: "main")
                store.selectedBufferID = WorkspaceStore.lockedVaultSelectionID
            }
            .disabled(store.isBusy || !store.canCreateVault)

            Button("Choose Vault Folder") {
                store.chooseVaultDirectory()
            }
            .disabled(store.hasLockedDraft)

            Button("Use iCloud Drive") { store.resetVaultDirectory() }
                .disabled(store.hasLockedDraft || store.isBusy || store.usesICloudVault)

            Button("Import Legacy Vault…") { store.importLegacyVault() }
                .disabled(!store.isLocked || store.isBusy || store.hasLockedDraft || !store.vaultExists)

            Divider()

            Button("Run Current Lisp Document") {
                store.runCurrentLispDocument()
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!store.canRunCurrentLispDocument)

            Button("Run Settings Lisp Query") {
                store.runLisp()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("Validate RQmod") {
                store.validateSelectedRqmod()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(store.selectedBuffer?.kind != .rqmod)

            Divider()

            Button("Theme: Light") {
                store.selectTheme(EditorTheme.light.id)
            }

            Button("Theme: Dark") {
                store.selectTheme(EditorTheme.dark.id)
            }

            Button("Theme: Qmacs") {
                store.selectTheme(EditorTheme.qMacs.id)
            }

            Divider()

            Button("Syntax: Auto") {
                store.selectSyntax(SyntaxProfile.automatic.id)
            }

            Button("Syntax: RQmod") {
                store.selectSyntax(SyntaxProfile.rqmod.id)
            }

            Button(store.isLocked ? "Unlock Vault" : "Lock Vault") {
                if store.isLocked { openWindow(id: "main") }
                store.toggleLock()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(store.isLocked && store.isBusy)
        }
    }
}
