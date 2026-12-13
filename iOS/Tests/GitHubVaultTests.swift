import Foundation
import XCTest
@testable import QmacsMobile

final class GitHubVaultTests: XCTestCase {
    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            do {
                let (code, data) = try XCTUnwrap(Self.handler)(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
        override func stopLoading() {}
    }

    private let config = try! MobileGitHubConfiguration(owner: "sample", repository: "notes", branch: "work/mobile", path: "Notes/My vault.qmacs")
    private func transport() -> GitHubVaultTransport {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        return GitHubVaultTransport(session: URLSession(configuration: config), credential: { _ in "test-token" })
    }
    private func json(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
    override func tearDown() { Stub.handler = nil; super.tearDown() }

    func testReadEncryptedBytesAndRevision() async throws {
        let data = Data("ciphertext".utf8)
        let sha = GitHubVaultTransport.blobID(data)
        Stub.handler = { req in
            XCTAssertEqual(req.url?.host, "api.github.com")
            XCTAssertEqual(req.url?.path, "/repos/sample/notes/contents/Notes/My vault.qmacs")
            XCTAssertEqual(URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "work/mobile")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            return (200, try self.json(["type":"file", "sha":sha, "size":data.count, "encoding":"base64", "content":data.base64EncodedString()]))
        }
        let result = try await transport().read(config)
        XCTAssertEqual(result.data, data)
        XCTAssertEqual(result.sha, sha)
    }

    func testMissingVaultRequiresAccessibleBranch() async throws {
        Stub.handler = { req in (req.url!.path.contains("/git/ref/") ? 200 : 404, Data()) }
        let missing = try await transport().read(config)
        XCTAssertNil(missing.data)
        Stub.handler = { _ in (404, Data()) }
        do { _ = try await transport().read(config); XCTFail("Private or missing repo must not look empty") }
        catch GitVaultError.inaccessible { }
    }

    func testBlobDownloadIsPinnedAndVerified() async throws {
        let bytes = Data("encrypted blob".utf8)
        let sha = GitHubVaultTransport.blobID(bytes)
        let metadata = try json(["type": "file", "sha": sha, "size": bytes.count, "encoding": "none"])
        var servedBytes = bytes
        Stub.handler = { req in
            if req.url!.path.contains("/contents/") { return (200, metadata) }
            XCTAssertEqual(req.url?.path, "/repos/sample/notes/git/blobs/" + sha)
            return (200, servedBytes)
        }
        let result = try await transport().read(config)
        XCTAssertEqual(result.data, bytes)
        servedBytes[0] ^= 0x01
        do {
            _ = try await transport().read(config)
            XCTFail("An unexpected blob must fail verification")
        } catch GitVaultError.invalidFile {}
    }

    func testCredentialIsIsolatedByRepositoryAndCanBeReplacedAndRemoved() throws {
        let owner = "qmacs-test-" + UUID().uuidString
        let first = try MobileGitHubConfiguration(owner: owner, repository: "one", branch: "main", path: "vault.qmacs")
        let second = try MobileGitHubConfiguration(owner: owner, repository: "two", branch: "main", path: "vault.qmacs")
        defer { try? MobileGitHubCredentials.removeToken(for: first) }
        try MobileGitHubCredentials.setToken("test-one", for: first)
        XCTAssertNil(try MobileGitHubCredentials.token(for: second))
        try MobileGitHubCredentials.setToken("test-two", for: first)
        XCTAssertEqual(try MobileGitHubCredentials.token(for: first), "test-two")
        try MobileGitHubCredentials.removeToken(for: first)
        XCTAssertNil(try MobileGitHubCredentials.token(for: first))
    }

    func testWritesUseGitRevisionAndSurfaceConflicts() async throws {
        let bytes = Data("ciphertext".utf8)
        let previous = String(repeating: "a", count: 40)
        let sha = GitHubVaultTransport.blobID(bytes)
        Stub.handler = { request in
            XCTAssertEqual(request.httpMethod, "PUT")
            // URLSession can deliver the request body as a stream to a URLProtocol.
            let body: Data
            if let data = request.httpBody { body = data }
            else {
                let stream = try XCTUnwrap(request.httpBodyStream)
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                var content = Data()
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    content.append(contentsOf: buffer.prefix(count))
                }
                body = content
            }
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String:String])
            XCTAssertEqual(payload["sha"], previous)
            XCTAssertEqual(payload["branch"], "work/mobile")
            XCTAssertEqual(payload["content"], bytes.base64EncodedString())
            return (200, try self.json(["content":["sha":sha]]))
        }
        let saved = try await transport().write(bytes, to: config, expectedSHA: previous)
        XCTAssertEqual(saved, sha)
        Stub.handler = { _ in (409, Data()) }
        do { _ = try await transport().write(bytes, to: config, expectedSHA: previous); XCTFail("Expected conflict") }
        catch GitVaultError.conflict { }
    }
}
