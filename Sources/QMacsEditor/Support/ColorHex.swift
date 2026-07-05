import AppKit
import SwiftUI

extension Color {
    init(hex: String, fallback: Color) {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))

        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            self = fallback
            return
        }

        switch cleaned.count {
        case 6:
            self.init(
                .sRGB,
                red: Double((value & 0xff0000) >> 16) / 255,
                green: Double((value & 0x00ff00) >> 8) / 255,
                blue: Double(value & 0x0000ff) / 255,
                opacity: 1
            )
        case 8:
            self.init(
                .sRGB,
                red: Double((value & 0xff000000) >> 24) / 255,
                green: Double((value & 0x00ff0000) >> 16) / 255,
                blue: Double((value & 0x0000ff00) >> 8) / 255,
                opacity: Double(value & 0x000000ff) / 255
            )
        default:
            self = fallback
        }
    }
}

extension NSColor {
    convenience init(hex: String, fallback: NSColor) {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))

        var value: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&value) else {
            self.init(cgColor: fallback.cgColor)!
            return
        }

        switch cleaned.count {
        case 6:
            self.init(
                calibratedRed: CGFloat((value & 0xff0000) >> 16) / 255,
                green: CGFloat((value & 0x00ff00) >> 8) / 255,
                blue: CGFloat(value & 0x0000ff) / 255,
                alpha: 1
            )
        case 8:
            self.init(
                calibratedRed: CGFloat((value & 0xff000000) >> 24) / 255,
                green: CGFloat((value & 0x00ff0000) >> 16) / 255,
                blue: CGFloat((value & 0x0000ff00) >> 8) / 255,
                alpha: CGFloat(value & 0x000000ff) / 255
            )
        default:
            self.init(cgColor: fallback.cgColor)!
        }
    }
}
