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

    static func encrypt(plaintext: String, password: String) throws -> String {
        let payload = try takeString(qmacs_core_encrypt_buffer(plaintext, password))
        return try unwrapCoreResult(payload)
    }

    static func decrypt(envelope: String, password: String) throws -> String {
        let payload = try takeString(qmacs_core_decrypt_buffer(envelope, password))
        return try unwrapCoreResult(payload)
    }

    static func createPasswordVerifier(password: String) throws -> String {
        let payload = try takeString(qmacs_core_create_password_verifier(password))
        return try unwrapCoreResult(payload)
    }

    static func verifyPassword(verifier: String, password: String) throws {
        let payload = try takeString(qmacs_core_verify_password(verifier, password))
        _ = try unwrapCoreResult(payload)
    }

    static func encryptMFASecret(_ secret: String, password: String) throws -> String {
        let payload = try takeString(qmacs_core_encrypt_mfa_secret(secret, password))
        return try unwrapCoreResult(payload)
    }

    static func decryptMFASecret(envelope: String, password: String) throws -> String {
        let payload = try takeString(qmacs_core_decrypt_mfa_secret(envelope, password))
        return try unwrapCoreResult(payload)
    }

    static func evalLisp(script: String, contextJSON: String) throws -> String {
        let payload = try takeString(qmacs_core_eval_lisp(script, contextJSON))
        return try unwrapCoreResult(payload)
    }

    static func validateRqmod(source: String) throws -> RqmodValidation {
        let payload = try takeString(qmacs_core_validate_rqmod(source))
        let validationJSON = try unwrapCoreResult(payload)
        guard let data = validationJSON.data(using: .utf8) else {
            throw QMacsCoreError.decode("RQmod validation was not valid UTF-8.")
        }
        return try decoder.decode(RqmodValidation.self, from: data)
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
