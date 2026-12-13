import SwiftUI
import UniformTypeIdentifiers

extension MobileVaultProvider {
    var symbol: String {
        switch self {
        case .iCloud: "icloud"
        case .googleDrive: "externaldrive.connected.to.line.below"
        case .dropbox: "shippingbox"
        case .gitHub, .git: "arrow.triangle.branch"
        case .other: "folder"
        }
    }
}

struct MobileSyncSettings: View {
    let workspace: MobileWorkspace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Vault location") {
                    Button {
                        if workspace.provider == .iCloud { dismiss() }
                        else { Task { if await workspace.chooseICloud() { dismiss() } } }
                    } label: { row("iCloud Drive", symbol: MobileVaultProvider.iCloud.symbol, selected: workspace.provider == .iCloud) }
                    ForEach([MobileVaultProvider.googleDrive, .dropbox], id: \.self) { provider in
                        NavigationLink {
                            ProviderLocationForm(workspace: workspace, provider: provider, finished: { dismiss() })
                        } label: { row(provider.title, symbol: provider.symbol, selected: workspace.provider == provider) }
                    }
                    NavigationLink {
                        List {
                            NavigationLink {
                                GitHubLocationForm(workspace: workspace, finished: { dismiss() })
                            } label: {
                                Label("GitHub Repository", systemImage: MobileVaultProvider.gitHub.symbol)
                            }
                            NavigationLink {
                                ProviderLocationForm(workspace: workspace, provider: .git, finished: { dismiss() })
                            } label: { Label("Git Working Copy in Files", systemImage: "folder") }
                        }
                        .navigationTitle("Git")
                    } label: { row("Git", symbol: MobileVaultProvider.git.symbol, selected: [.git, .gitHub].contains(workspace.provider)) }
                    NavigationLink {
                        ProviderLocationForm(workspace: workspace, provider: .other, finished: { dismiss() })
                    } label: { row("Other Files Location", symbol: MobileVaultProvider.other.symbol, selected: workspace.provider == .other) }
                }
                Section("Current location") {
                    Label(workspace.provider.title, systemImage: workspace.provider.symbol)
                    Text(workspace.provider.instructions).foregroundStyle(.secondary)
                }
                Section {
                    Link("Privacy Policy", destination: URL(string: "https://q-macs-editor.vercel.app/privacy.html")!)
                    Link("Support", destination: URL(string: "https://q-macs-editor.vercel.app/support.html")!)
                }
            }
            .navigationTitle("Vault Sync")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .disabled(workspace.busy)
        }
    }

    private func row(_ title: String, symbol: String, selected: Bool) -> some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(.primary)
            Spacer()
            if selected {
                Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(.tint)
                    .accessibilityLabel("Selected")
            }
        }
    }
}

private struct ProviderLocationForm: View {
    let workspace: MobileWorkspace
    let provider: MobileVaultProvider
    let finished: () -> Void
    @State private var choosing = false
    @State private var chooseFolder = true
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Text(provider.instructions)
                Button("Choose Folder…", systemImage: "folder") { chooseFolder = true; choosing = true }
                Button("Open Existing Vault…", systemImage: "lock.doc") { chooseFolder = false; choosing = true }
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle(provider.title).navigationBarTitleDisplayMode(.inline)
        .disabled(workspace.busy)
        .fileImporter(isPresented: $choosing, allowedContentTypes: chooseFolder ? [.folder] : [.data],
                      allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                let folder = chooseFolder
                Task {
                    if await workspace.choose(provider, url: url, folder: folder) { finished() }
                    else { error = workspace.failure }
                }
            } catch let problem as NSError where problem.domain == NSCocoaErrorDomain && problem.code == NSUserCancelledError {
                return
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct GitHubLocationForm: View {
    let workspace: MobileWorkspace
    let finished: () -> Void
    @State private var owner = ""
    @State private var repository = ""
    @State private var branch = "main"
    @State private var path = "vault.qmacs"
    @State private var token = ""
    @State private var error: String?
    @State private var savedConfiguration: MobileGitHubConfiguration?
    @State private var confirmForget = false

    var body: some View {
        Form {
            Section("GitHub repository") {
                TextField("Owner or organization", text: $owner)
                TextField("Repository", text: $repository)
                LabeledContent("Branch") { TextField("main", text: $branch).multilineTextAlignment(.trailing) }
                LabeledContent("File path") { TextField("vault.qmacs", text: $path).multilineTextAlignment(.trailing) }
            }
            Section {
                SecureField("Access token", text: $token)
                if let savedConfiguration, owner == savedConfiguration.owner, repository == savedConfiguration.repository {
                    Button("Forget Saved Token…", role: .destructive) { confirmForget = true }
                }
            } header: {
                Text("Authentication")
            } footer: {
                Text("Use a token with Contents read and write access to this repository. Leave the field empty to reuse its saved token on this device.")
            }
            Section {
                Button("Use Repository") {
                    do {
                        let config = try MobileGitHubConfiguration(owner: owner, repository: repository, branch: branch, path: path)
                        Task {
                            if await workspace.chooseGit(config, token: token) { token = ""; finished() }
                            else { error = workspace.failure }
                        }
                    } catch { self.error = error.localizedDescription }
                }.disabled(workspace.busy || owner.isEmpty || repository.isEmpty || branch.isEmpty || path.isEmpty)
            } footer: {
                Text("Saving commits the encrypted vault file to the selected branch. The repository and branch must already exist.")
            }
            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .navigationTitle("GitHub").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this repository’s saved token?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget Saved Token", role: .destructive) {
                guard let config = savedConfiguration else { return }
                do {
                    try MobileGitHubCredentials.removeToken(for: config)
                    savedConfiguration = nil
                } catch { self.error = error.localizedDescription }
            }
        }
        .task {
            if let config = await workspace.gitConfiguration() {
                owner = config.owner
                repository = config.repository
                branch = config.branch
                path = config.path
                if (try? MobileGitHubCredentials.token(for: config)) != nil { savedConfiguration = config }
            }
        }
    }
}
