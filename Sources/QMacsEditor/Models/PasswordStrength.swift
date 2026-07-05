import Foundation

struct PasswordStrength: Hashable {
    var isStrong: Bool
    var score: Int
    var summary: String
    var failures: [String]

    static func evaluate(_ password: String) -> PasswordStrength {
        var score = 0
        var failures: [String] = []

        if password.count >= 16 {
            score += 2
        } else {
            failures.append("Use at least 16 characters.")
        }

        if password.count >= 24 {
            score += 1
        }

        let hasLower = password.rangeOfCharacter(from: .lowercaseLetters) != nil
        let hasUpper = password.rangeOfCharacter(from: .uppercaseLetters) != nil
        let hasDigit = password.rangeOfCharacter(from: .decimalDigits) != nil
        let hasSymbol = password.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) != nil
        let hasSpace = password.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
        let classes = [hasLower, hasUpper, hasDigit, hasSymbol].filter { $0 }.count

        if classes >= 3 || (hasSpace && password.count >= 24) {
            score += 2
        } else {
            failures.append("Use a passphrase or mix upper, lower, digits, and symbols.")
        }

        if Set(password.lowercased()).count >= 10 {
            score += 1
        } else {
            failures.append("Avoid repeated characters.")
        }

        let lowered = password.lowercased()
        let bannedFragments = ["password", "qmacs", "q-macs", "admin", "letmein", "welcome"]
        if bannedFragments.contains(where: { lowered.contains($0) }) {
            failures.append("Avoid obvious words such as password, admin, or qmacs.")
        }

        let bannedSequences = ["123456", "abcdef", "qwerty", "111111", "000000"]
        if bannedSequences.contains(where: { lowered.contains($0) }) {
            failures.append("Avoid keyboard or numeric sequences.")
        }

        let isStrong = failures.isEmpty && score >= 5
        let summary = if password.isEmpty {
            "Required before vault creation"
        } else if isStrong {
            "Strong"
        } else {
            "Weak: \(failures.first ?? "increase complexity")"
        }

        return PasswordStrength(isStrong: isStrong, score: score, summary: summary, failures: failures)
    }
}
