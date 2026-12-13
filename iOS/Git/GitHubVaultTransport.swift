import Foundation
import CryptoKit

private final class GitHubRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct GitHubVaultTransport {
    private struct FileInfo: Decodable {
        let type: String
        let sha: String
        let size: Int
        let encoding: String?
        let content: String?
    }
    private struct CommitResult: Decodable {
        struct Blob: Decodable { let sha: String }
        let content: Blob
    }
    private struct Commit: Encodable {
        let message = "Save encrypted Qmacs vault"
        let content: String
        let branch: String
        let sha: String?
    }

    private static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config, delegate: GitHubRedirectPolicy(), delegateQueue: nil)
    }()

    private let session: URLSession
    private let credential: (MobileGitHubConfiguration) throws -> String?

    init() {
        self.init(session: Self.sharedSession, credential: MobileGitHubCredentials.token(for:))
    }

    init(session: URLSession, credential: @escaping (MobileGitHubConfiguration) throws -> String?) {
        self.session = session
        self.credential = credential
    }

    private func request(_ configuration: MobileGitHubConfiguration, components: [String], ref: Bool = false,
                         media: String = "application/vnd.github+json") throws -> URLRequest {
        var url = URL(string: "https://api.github.com/repos")!
        for part in [configuration.owner, configuration.repository] + components {
            url.appendPathComponent(part)
        }
        if ref { url.append(queryItems: [URLQueryItem(name: "ref", value: configuration.branch)]) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(media, forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let token = try credential(configuration) { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (body, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitVaultError.invalidFile }
        return (body, http.statusCode)
    }

    func read(_ configuration: MobileGitHubConfiguration) async throws -> (data: Data?, sha: String?) {
        let path = ["contents"] + configuration.path.components(separatedBy: "/")
        let (metadata, code) = try await send(request(configuration, components: path, ref: true, media: "application/vnd.github.object+json"))
        if code == 404 {
            // A private repository with an invalid token also returns 404. Confirm the branch before offering to create a vault.
            let branch = ["git", "ref", "heads"] + configuration.branch.components(separatedBy: "/")
            let (_, branchStatus) = try await send(request(configuration, components: branch))
            guard branchStatus == 200 else { throw GitVaultError.inaccessible }
            return (nil, nil)
        }
        guard code == 200 else { throw GitVaultError.http(code) }
        let info = try JSONDecoder().decode(FileInfo.self, from: metadata)
        guard info.type == "file", info.size >= 0, info.sha.count == 40, info.sha.allSatisfy(\.isHexDigit) else { throw GitVaultError.invalidFile }
        guard info.size <= FileVaultService.maximumVaultFileBytes else { throw GitVaultError.tooLarge }
        let bytes: Data
        if info.encoding == "base64", let encoded = info.content, let decoded = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) {
            bytes = decoded
        } else {
            // Pin the raw download to the same immutable Git object used for conflict detection.
            let (blob, status) = try await send(request(configuration, components: ["git","blobs",info.sha], media: "application/vnd.github.raw+json"))
            guard status == 200 else { throw GitVaultError.http(status) }
            bytes = blob
        }
        guard bytes.count == info.size, Self.blobID(bytes) == info.sha else { throw GitVaultError.invalidFile }
        return (bytes, info.sha)
    }

    func write(_ data: Data, to configuration: MobileGitHubConfiguration, expectedSHA: String?) async throws -> String {
        guard data.count <= FileVaultService.maximumVaultFileBytes else { throw GitVaultError.tooLarge }
        var req = try request(configuration, components: ["contents"] + configuration.path.components(separatedBy: "/"))
        guard req.value(forHTTPHeaderField: "Authorization") != nil else { throw GitVaultError.tokenMissing }
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(Commit(content: data.base64EncodedString(), branch: configuration.branch, sha: expectedSHA))
        let (body, status) = try await send(req)
        if status == 409 || status == 422 { throw GitVaultError.conflict }
        guard status == 200 || status == 201 else { throw GitVaultError.http(status) }
        let sha = try JSONDecoder().decode(CommitResult.self, from: body).content.sha
        guard sha == Self.blobID(data) else { throw GitVaultError.invalidFile }
        return sha
    }

    // GitHub's Git object identifier. Vault confidentiality and authentication are provided separately by the shared Rust codec.
    static func blobID(_ data: Data) -> String {
        var hash = Insecure.SHA1()
        hash.update(data: Data("blob \(data.count)\0".utf8))
        hash.update(data: data)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
