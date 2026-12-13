import CQMacsCore
import Foundation

enum QMacsCoreError: Error, LocalizedError {
    case nullResult
    case core(String)
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .nullResult:
            "Rust core returned no data."
        case .core(let message):
            message
        case .decode(let message):
            message
        }
    }
}

enum QMacsCoreBridge {
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    static func version() throws -> String {
        try takeString(qmacs_core_version())
    }

    static func cryptoManifest() throws -> CryptoManifest {
        let payload = try takeString(qmacs_core_crypto_manifest_json())
        guard let data = payload.data(using: .utf8) else {
            throw QMacsCoreError.decode("Manifest was not valid UTF-8.")
        }
        return try decoder.decode(CryptoManifest.self, from: data)
    }

    // The Rust ABI operates on one bounded binary allocation. In particular,
    // no full-size image or plaintext is converted to a C string or base64.
    static func sealImage(_ payload: Data, password: String, byteCount: Int) throws -> Data {
        try validatePassword(password)
        guard !payload.isEmpty, byteCount > 0, byteCount <= FileVaultService.maximumVaultFileBytes else {
            throw VaultFormatError.unsupportedFormat
        }
        guard payload.count <= byteCount else { throw VaultFormatError.imageFull }
        var image = Data(count: byteCount)
        image.replaceSubrange(0..<payload.count, with: payload)
        let count = transformImage(&image, password: password, payloadLength: payload.count)
        guard count == byteCount else {
            image.resetBytes(in: 0..<image.count)
            if count == -2 { throw VaultFormatError.imageFull }
            throw QMacsCoreError.core("Could not encrypt the vault image.")
        }
        return image
    }

    static func openImage(_ image: Data, password: String) throws -> Data {
        try validatePassword(password)
        guard image.count <= FileVaultService.maximumVaultFileBytes else { throw VaultFormatError.oversizedFile }
        var buffer = image
        let count = transformImage(&buffer, password: password, payloadLength: 0)
        guard count > 0, count < image.count else {
            throw QMacsCoreError.core("Incorrect master password or damaged vault image.")
        }
        buffer.count = count
        return buffer
    }

    private static func transformImage(_ data: inout Data, password: String, payloadLength: Int) -> Int {
        withUTF8(password) { pointer, length in
            data.withUnsafeMutableBytes { raw in
                qmacs_core_vault_image(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, payloadLength, pointer, length)
            }
        }
    }

    static func encrypt(plaintext: String, password: String) throws -> String {
        try validatePassword(password)
        let payload = try callUTF8Pair(plaintext, password, using: qmacs_core_encrypt_buffer_utf8)
        return try unwrapCoreResult(payload)
    }

    static func decrypt(envelope: String, password: String) throws -> String {
        try validatePassword(password)
        let payload = try callUTF8Pair(envelope, password, using: qmacs_core_decrypt_buffer_utf8)
        return try unwrapCoreResult(payload)
    }

    static func createPasswordVerifier(password: String) throws -> String {
        try validatePassword(password)
        let payload = try callUTF8(password, using: qmacs_core_create_password_verifier_utf8)
        return try unwrapCoreResult(payload)
    }

    static func verifyPassword(verifier: String, password: String) throws {
        try validatePassword(password)
        let payload = try callUTF8Pair(verifier, password, using: qmacs_core_verify_password_utf8)
        _ = try unwrapCoreResult(payload)
    }

    static func encryptMFASecret(_ secret: String, password: String) throws -> String {
        try validatePassword(password)
        let payload = try callUTF8Pair(secret, password, using: qmacs_core_encrypt_mfa_secret_utf8)
        return try unwrapCoreResult(payload)
    }

    static func decryptMFASecret(envelope: String, password: String) throws -> String {
        try validatePassword(password)
        let payload = try callUTF8Pair(envelope, password, using: qmacs_core_decrypt_mfa_secret_utf8)
        return try unwrapCoreResult(payload)
    }

    static func evalLisp(script: String, contextJSON: String) throws -> String {
        let payload = try callUTF8Pair(script, contextJSON, using: qmacs_core_eval_lisp_utf8)
        return try unwrapCoreResult(payload)
    }

    static func validateRqmod(source: String) throws -> RqmodValidation {
        let payload = try callUTF8(source, using: qmacs_core_validate_rqmod_utf8)
        let validationJSON = try unwrapCoreResult(payload)
        guard let data = validationJSON.data(using: .utf8) else {
            throw QMacsCoreError.decode("RQmod validation was not valid UTF-8.")
        }
        return try decoder.decode(RqmodValidation.self, from: data)
    }

    static func validatePassword(_ password: String) throws {
        guard !password.isEmpty else {
            throw QMacsCoreError.core("Master password required.")
        }
        guard !password.utf8.contains(0) else {
            throw QMacsCoreError.core("Passwords must not contain NUL characters.")
        }
        guard password.utf8.count <= 4096 else {
            throw QMacsCoreError.core("Passwords must not exceed 4096 UTF-8 bytes.")
        }
    }

    private typealias UTF8Function = (UnsafePointer<UInt8>?, Int) -> UnsafeMutablePointer<CChar>?
    private typealias UTF8PairFunction = (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int) -> UnsafeMutablePointer<CChar>?

    private static func callUTF8(_ value: String, using function: UTF8Function) throws -> String {
        try withUTF8(value) { pointer, count in
            try takeString(function(pointer, count))
        }
    }

    private static func callUTF8Pair(_ first: String, _ second: String, using function: UTF8PairFunction) throws -> String {
        try withUTF8(first) { firstPointer, firstCount in
            try withUTF8(second) { secondPointer, secondCount in
                try takeString(function(firstPointer, firstCount, secondPointer, secondCount))
            }
        }
    }

    private static func withUTF8<T>(_ value: String, _ body: (UnsafePointer<UInt8>?, Int) throws -> T) rethrows -> T {
        var bytes = Array(value.utf8)
        defer {
            // Best-effort cleanup of this bridge's temporary allocation. Swift
            // String copies elsewhere are outside this allocation's ownership.
            bytes.withUnsafeMutableBufferPointer { buffer in
                for index in buffer.indices {
                    buffer[index] = 0
                }
            }
        }
        return try bytes.withUnsafeBufferPointer { buffer in
            try body(buffer.baseAddress, buffer.count)
        }
    }

    private static func takeString(_ pointer: UnsafeMutablePointer<CChar>?) throws -> String {
        guard let pointer else {
            throw QMacsCoreError.nullResult
        }
        defer {
            qmacs_core_free_string(pointer)
        }
        return String(cString: pointer)
    }

    private static func unwrapCoreResult(_ payload: String) throws -> String {
        guard let data = payload.data(using: .utf8) else {
            throw QMacsCoreError.decode("Core result was not valid UTF-8.")
        }

        let result = try decoder.decode(CoreResult.self, from: data)
        if result.ok, let value = result.value {
            return value
        }
        throw QMacsCoreError.core(result.error ?? "Unknown core error.")
    }
}

private struct CoreResult: Decodable {
    var ok: Bool
    var value: String?
    var error: String?
}
