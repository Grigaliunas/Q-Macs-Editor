import Foundation

struct CloudVaultLocation: Equatable, Sendable {
    let directory: URL
    let accountID: String
    let vaultExists: Bool
}

struct MacCloudVaultResolver: Sendable {
    private let cloudFolder: @Sendable () throws -> CloudVaultDocuments.Folder
    private let networkAvailable: @Sendable () async -> Bool
    private let cloudInventory: @Sendable (URL) async throws -> Bool

    init(cloudFolder: @escaping @Sendable () throws -> CloudVaultDocuments.Folder = { try CloudVaultDocuments.defaultCloudFolder() },
         networkAvailable: @escaping @Sendable () async -> Bool = { await CloudVaultDocuments.hasNetworkRoute() },
         cloudInventory: @escaping @Sendable (URL) async throws -> Bool = { try await CloudVaultDocuments.discoverCloudVault(at: $0) }) {
        self.cloudFolder = cloudFolder
        self.networkAvailable = networkAvailable
        self.cloudInventory = cloudInventory
    }

    func resolve() async throws -> CloudVaultLocation {
        try Task.checkCancellation()
        let folder = try cloudFolder()
        try FileManager.default.createDirectory(at: folder.directory, withIntermediateDirectories: true)
        let url = FileVaultService().vaultURL(in: folder.directory)
        var exists = try CloudVaultDocuments.cachedVaultExists(at: url)
        if !exists {
            guard await networkAvailable() else { throw CloudVaultAccessError.inventoryUnavailable }
            let remote = try await cloudInventory(url)
            try Task.checkCancellation()
            exists = try CloudVaultDocuments.cachedVaultExists(at: url)
            if remote && !exists { throw CloudVaultAccessError.downloading }
        }
        let location = CloudVaultLocation(directory: folder.directory, accountID: folder.identity, vaultExists: exists)
        try accountCheck(for: location)()
        return location
    }

    func accountCheck(for location: CloudVaultLocation) -> @Sendable () throws -> Void {
        {
            let folder = try cloudFolder()
            guard folder.directory == location.directory, folder.identity == location.accountID else {
                throw CloudVaultAccessError.changedAccount
            }
        }
    }
}
