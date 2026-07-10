import SwiftUI

struct QMacsCommands: Commands {
    let store: WorkspaceStore
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .windowList) {
            Button("Qmacs Editor Window") {
                openWindow(id: "main")
            }
            .keyboardShortcut("0", modifiers: [.command])
        }

        CommandGroup(replacing: .newItem) {
            Menu("New File") {
                Button("Note") {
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

            Button("Close Buffer") {
                store.deleteSelectedBuffer()
            }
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
                store.loadEncryptedVault()
            }
            .keyboardShortcut("u", modifiers: [.command, .shift])
            .disabled(!store.isLocked || !store.vaultExists)

            Button("Create Encrypted Vault") {
                store.createVault()
            }
            .disabled(!store.isLocked || store.vaultExists)

            Button("Choose Vault Folder") {
                store.chooseVaultDirectory()
            }

            Divider()

            Button("Run Lisp") {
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
                store.toggleLock()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        }
    }
}
