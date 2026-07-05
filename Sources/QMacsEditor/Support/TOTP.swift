import CryptoKit
import Foundation
import Security

enum TOTPError: LocalizedError {
    case invalidSecret
    case randomFailure

    var errorDescription: String? {
        switch self {
        case .invalidSecret:
            "Invalid TOTP secret"
        case .randomFailure:
            "Unable to generate random TOTP secret"
        }
    }
}

enum TOTP {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
    private static let period: TimeInterval = 30
    private static let digits = 6

    static func generateSecret(byteCount: Int = 20) throws -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let result = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        guard result == errSecSuccess else {
            throw TOTPError.randomFailure
        }
        return base32Encode(Data(bytes))
    }

    static func validate(code: String, secret: String, date: Date = .now, window: Int = 1) -> Bool {
        let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedCode.count == digits, normalizedCode.allSatisfy(\.isNumber) else {
            return false
        }

        for offset in (-window)...window {
            if let generated = generateCode(secret: secret, date: date.addingTimeInterval(TimeInterval(offset) * period)),
               generated == normalizedCode {
                return true
            }
        }
        return false
    }

    static func otpauthURI(secret: String, account: String = "Vault") -> String {
        var components = URLComponents()
        components.scheme = "otpauth"
        components.host = "totp"
        components.path = "/Q-Macs Editor:\(account)"
        components.queryItems = [
            URLQueryItem(name: "secret", value: secret),
            URLQueryItem(name: "issuer", value: "Q-Macs Editor"),
            URLQueryItem(name: "algorithm", value: "SHA1"),
            URLQueryItem(name: "digits", value: "\(digits)"),
            URLQueryItem(name: "period", value: "\(Int(period))")
        ]
        return components.string ?? "otpauth://totp/Q-Macs%20Editor:\(account)?secret=\(secret)"
    }

    private static func generateCode(secret: String, date: Date) -> String? {
        guard let keyData = base32Decode(secret) else {
            return nil
        }

        let counter = UInt64(floor(date.timeIntervalSince1970 / period))
        let counterBytes = withUnsafeBytes(of: counter.bigEndian, Array.init)
        let key = SymmetricKey(data: keyData)
        let hash = HMAC<Insecure.SHA1>.authenticationCode(for: Data(counterBytes), using: key)
        let bytes = Array(hash)
        let offset = Int(bytes.last ?? 0) & 0x0f
        guard offset + 3 < bytes.count else {
            return nil
        }

        let binary = (UInt32(bytes[offset] & 0x7f) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
        let otp = binary % UInt32(pow(10.0, Double(digits)))
        return String(format: "%0*u", digits, otp)
    }

    private static func base32Encode(_ data: Data) -> String {
        var output = ""
        var buffer = 0
        var bitsLeft = 0

        for byte in data {
            buffer = (buffer << 8) | Int(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                let index = (buffer >> (bitsLeft - 5)) & 0x1f
                output.append(alphabet[index])
                bitsLeft -= 5
            }
        }

        if bitsLeft > 0 {
            let index = (buffer << (5 - bitsLeft)) & 0x1f
            output.append(alphabet[index])
        }

        return output
    }

    private static func base32Decode(_ value: String) -> Data? {
        var buffer = 0
        var bitsLeft = 0
        var output = [UInt8]()

        for scalar in value.uppercased().unicodeScalars {
            guard scalar != "=", scalar != " " else {
                continue
            }
            guard let index = alphabet.firstIndex(of: Character(scalar)) else {
                return nil
            }
            buffer = (buffer << 5) | index
            bitsLeft += 5

            if bitsLeft >= 8 {
                output.append(UInt8((buffer >> (bitsLeft - 8)) & 0xff))
                bitsLeft -= 8
            }
        }

        return Data(output)
    }
}
