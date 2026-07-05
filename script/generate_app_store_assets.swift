#!/usr/bin/env swift

import AppKit
import Foundation

let rootURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resourcesURL = rootURL.appendingPathComponent("Sources/QMacsEditor/Resources", isDirectory: true)
let iconsetURL = resourcesURL.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let appStoreURL = rootURL.appendingPathComponent("AppStore", isDirectory: true)
let iconOutputURL = appStoreURL.appendingPathComponent("Icons", isDirectory: true)
let screenshotOutputURL = appStoreURL.appendingPathComponent("Screenshots/en-US", isDirectory: true)

let fileManager = FileManager.default
for directory in [resourcesURL, iconsetURL, iconOutputURL, screenshotOutputURL] {
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
}

struct HexColor {
    let value: String

    var nsColor: NSColor {
        var hex = value.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if hex.count == 3 {
            hex = hex.map { "\($0)\($0)" }.joined()
        }

        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)

        let red = CGFloat((int >> 16) & 0xff) / 255
        let green = CGFloat((int >> 8) & 0xff) / 255
        let blue = CGFloat(int & 0xff) / 255

        return NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1)
    }
}

func color(_ value: String) -> NSColor {
    HexColor(value: value).nsColor
}

func image(width: Int, height: Int, draw: (NSRect) -> Void) -> NSImage {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!

    let previousContext = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSGraphicsContext.current?.imageInterpolation = .high
    draw(NSRect(x: 0, y: 0, width: width, height: height))
    context.flush()
    NSGraphicsContext.current = previousContext

    return NSImage(cgImage: context.makeImage()!, size: NSSize(width: width, height: height))
}

func writePNG(_ image: NSImage, to url: URL) throws {
    guard
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
        let bitmap = Optional(NSBitmapImageRep(cgImage: cgImage)),
        let png = bitmap.representation(using: .png, properties: [:])
    else {
        throw NSError(domain: "QMacsAssetGeneration", code: 1)
    }
    try png.write(to: url)
}

func drawText(
    _ text: String,
    in rect: NSRect,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = .labelColor,
    alignment: NSTextAlignment = .left,
    monospaced: Bool = false
) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byTruncatingTail
    paragraph.lineSpacing = size * 0.2

    let font = monospaced
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)

    let string = NSAttributedString(
        string: text,
        attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
    )
    string.draw(in: rect)
}

func rounded(_ rect: NSRect, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 1) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}

func drawBadge(_ text: String, rect: NSRect, tint: NSColor) {
    rounded(rect, radius: 15, fill: tint.withAlphaComponent(0.12), stroke: tint.withAlphaComponent(0.35))
    drawText(text, in: rect.insetBy(dx: 16, dy: 8), size: 24, weight: .medium, color: tint)
}

func appIcon(size: Int) -> NSImage {
    image(width: size, height: size) { bounds in
        let scale = bounds.width / 1024
        let background = NSGradient(colors: [
            color("233449"),
            color("1E6267"),
            color("EEF1E7")
        ])!
        background.draw(in: bounds, angle: 118)

        let plate = bounds.insetBy(dx: 56 * scale, dy: 56 * scale)
        rounded(
            plate,
            radius: 196 * scale,
            fill: color("FFFFFF").withAlphaComponent(0.10),
            stroke: color("FFFFFF").withAlphaComponent(0.24),
            lineWidth: 4 * scale
        )

        let shadowOffset = 18 * scale
        rounded(
            NSRect(x: 190 * scale + shadowOffset, y: 108 * scale - shadowOffset, width: 644 * scale, height: 782 * scale),
            radius: 72 * scale,
            fill: color("0B1722").withAlphaComponent(0.22)
        )

        let page = NSRect(x: 190 * scale, y: 108 * scale, width: 644 * scale, height: 782 * scale)
        rounded(
            page,
            radius: 72 * scale,
            fill: color("FFF9EA"),
            stroke: color("E6D9B8"),
            lineWidth: 5 * scale
        )

        let binding = NSRect(x: 190 * scale, y: 756 * scale, width: 644 * scale, height: 134 * scale)
        rounded(
            binding,
            radius: 72 * scale,
            fill: color("195F66"),
            stroke: color("9FE4DC").withAlphaComponent(0.45),
            lineWidth: 5 * scale
        )
        color("195F66").setFill()
        NSRect(x: binding.minX, y: binding.minY, width: binding.width, height: 70 * scale).fill()

        for index in 0..<6 {
            let centerX = (278 + CGFloat(index) * 94) * scale
            let ringRect = NSRect(x: centerX - 22 * scale, y: 798 * scale, width: 44 * scale, height: 44 * scale)
            color("E8F7F4").setFill()
            NSBezierPath(ovalIn: ringRect).fill()
            color("0F3F47").setFill()
            NSBezierPath(ovalIn: ringRect.insetBy(dx: 11 * scale, dy: 11 * scale)).fill()
        }

        color("D65A58").withAlphaComponent(0.72).setStroke()
        let margin = NSBezierPath()
        margin.move(to: NSPoint(x: 312 * scale, y: 186 * scale))
        margin.line(to: NSPoint(x: 312 * scale, y: 728 * scale))
        margin.lineWidth = 5 * scale
        margin.stroke()

        for index in 0..<7 {
            let y = (246 + CGFloat(index) * 70) * scale
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 360 * scale, y: y))
            line.line(to: NSPoint(x: 744 * scale, y: y))
            color("9FC4D1").withAlphaComponent(0.56).setStroke()
            line.lineWidth = 5 * scale
            line.stroke()
        }

        drawText(
            "Q",
            in: NSRect(x: 338 * scale, y: 352 * scale, width: 348 * scale, height: 270 * scale),
            size: 285 * scale,
            weight: .heavy,
            color: color("173B49"),
            alignment: .center
        )

        let foldedCorner = NSBezierPath()
        foldedCorner.move(to: NSPoint(x: 744 * scale, y: 108 * scale))
        foldedCorner.line(to: NSPoint(x: 834 * scale, y: 198 * scale))
        foldedCorner.line(to: NSPoint(x: 834 * scale, y: 108 * scale))
        foldedCorner.close()
        color("EFE3C7").setFill()
        foldedCorner.fill()
        color("D8C7A7").setStroke()
        foldedCorner.lineWidth = 4 * scale
        foldedCorner.stroke()
    }
}

func drawWindowChrome(_ frame: NSRect) {
    rounded(frame, radius: 26, fill: color("F8F9FB"), stroke: color("CED4DE"), lineWidth: 2)
    rounded(NSRect(x: frame.minX, y: frame.maxY - 86, width: frame.width, height: 86), radius: 26, fill: color("EDF1F6"))
    color("EDF1F6").setFill()
    NSRect(x: frame.minX, y: frame.maxY - 110, width: frame.width, height: 40).fill()
    for (index, dotColor) in [color("FF5F57"), color("FFBD2E"), color("28C840")].enumerated() {
        dotColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: frame.minX + 34 + CGFloat(index) * 34, y: frame.maxY - 54, width: 18, height: 18)).fill()
    }
    drawText("Q-Macs Editor", in: NSRect(x: frame.midX - 180, y: frame.maxY - 61, width: 360, height: 30), size: 22, weight: .medium, color: color("394354"), alignment: .center)
}

func drawSidebar(_ rect: NSRect, selected: String = "Mobilization Readiness") {
    color("E6EBF2").setFill()
    rect.fill()
    drawText("Buffers", in: NSRect(x: rect.minX + 34, y: rect.maxY - 142, width: 240, height: 28), size: 22, weight: .semibold, color: color("657084"))

    let rows = [
        ("Mobilization Readiness", "ops offline"),
        ("Crypto Dashboard", "pqc security"),
        ("Lisp Scratch", "automation lisp"),
        ("Encrypted Sync Plan", "sync pqc"),
        ("Incident Brief", "draft response")
    ]

    for (index, row) in rows.enumerated() {
        let y = rect.maxY - 205 - CGFloat(index) * 86
        let rowRect = NSRect(x: rect.minX + 18, y: y, width: rect.width - 36, height: 66)
        if row.0 == selected {
            rounded(rowRect, radius: 12, fill: color("D7E3F1"), stroke: color("AEBED2"))
        }
        drawText(row.0, in: NSRect(x: rowRect.minX + 54, y: rowRect.maxY - 31, width: rowRect.width - 70, height: 25), size: 21, weight: .medium, color: color("1F2937"))
        drawText(row.1, in: NSRect(x: rowRect.minX + 54, y: rowRect.minY + 10, width: rowRect.width - 70, height: 20), size: 17, color: color("697586"))
        let iconRect = NSRect(x: rowRect.minX + 19, y: rowRect.minY + 21, width: 22, height: 22)
        color(row.0 == selected ? "2962FF" : "8792A2").setStroke()
        let path = NSBezierPath(roundedRect: iconRect, xRadius: 5, yRadius: 5)
        path.lineWidth = 2
        path.stroke()
    }
}

func drawInspector(_ rect: NSRect, mode: String) {
    color("F4F6F9").setFill()
    rect.fill()
    drawText("Inspector", in: NSRect(x: rect.minX + 34, y: rect.maxY - 142, width: 240, height: 30), size: 24, weight: .semibold, color: color("202938"))

    let cards: [(String, [String], String)] = mode == "lisp" ? [
        ("Lisp", ["(find-tag \"pqc\")", "Crypto Dashboard", "Encrypted Sync Plan"], "function"),
        ("Context", ["5 buffers indexed", "318 words available"], "doc.text.magnifyingglass"),
        ("Status", ["Lisp evaluated", "Core 0.1.0"], "checkmark.seal")
    ] : [
        ("Vault", ["Encrypted file vault", "Argon2id + XChaCha20"], "externaldrive.badge.lock"),
        ("Crypto", ["XChaCha20-Poly1305", "ML-KEM gate reserved", "ML-DSA gate reserved"], "lock.shield"),
        ("Metadata", ["tags: ops, offline", "Updated today"], "tag")
    ]

    for (index, card) in cards.enumerated() {
        let cardRect = NSRect(x: rect.minX + 28, y: rect.maxY - 300 - CGFloat(index) * 245, width: rect.width - 56, height: 198)
        rounded(cardRect, radius: 14, fill: color("FFFFFF"), stroke: color("D9E0EA"))
        drawText(card.0, in: NSRect(x: cardRect.minX + 24, y: cardRect.maxY - 48, width: cardRect.width - 48, height: 26), size: 22, weight: .semibold, color: color("202938"))
        for (lineIndex, line) in card.1.enumerated() {
            drawText(line, in: NSRect(x: cardRect.minX + 24, y: cardRect.maxY - 86 - CGFloat(lineIndex) * 34, width: cardRect.width - 48, height: 24), size: 19, color: color("667085"), monospaced: line.contains("("))
        }
    }
}

func drawEditorScreenshot(title: String, subtitle: String, bodyLines: [String], badges: [String], selected: String, inspectorMode: String, filename: String) throws {
    let screenshot = image(width: 2880, height: 1800) { bounds in
        NSGradient(colors: [color("EEF3F7"), color("E9EEF6")])!.draw(in: bounds, angle: 90)
        let frame = NSRect(x: 160, y: 120, width: 2560, height: 1560)
        drawWindowChrome(frame)

        let contentTop = frame.maxY - 86
        let sidebar = NSRect(x: frame.minX, y: frame.minY, width: 510, height: contentTop - frame.minY)
        let inspector = NSRect(x: frame.maxX - 620, y: frame.minY, width: 620, height: contentTop - frame.minY)
        let editor = NSRect(x: sidebar.maxX, y: frame.minY, width: frame.width - sidebar.width - inspector.width, height: contentTop - frame.minY)

        drawSidebar(sidebar, selected: selected)
        drawInspector(inspector, mode: inspectorMode)

        color("FFFFFF").setFill()
        editor.fill()
        drawText(title, in: NSRect(x: editor.minX + 54, y: editor.maxY - 118, width: editor.width - 108, height: 50), size: 38, weight: .semibold, color: color("1F2937"))
        drawText(subtitle, in: NSRect(x: editor.minX + 56, y: editor.maxY - 166, width: editor.width - 112, height: 32), size: 22, color: color("667085"))

        for (index, badge) in badges.enumerated() {
            drawBadge(badge, rect: NSRect(x: editor.minX + 54 + CGFloat(index) * 250, y: editor.maxY - 224, width: 226, height: 44), tint: index == 1 ? color("7D4BD6") : color("0E8F82"))
        }

        rounded(NSRect(x: editor.minX + 48, y: editor.minY + 56, width: editor.width - 96, height: editor.height - 330), radius: 14, fill: color("F7F9FC"), stroke: color("DCE3ED"))

        var cursorY = editor.maxY - 332
        for line in bodyLines {
            let lineColor = line.hasPrefix("#") ? color("111827") : color("344054")
            let fontSize: CGFloat = line.hasPrefix("#") ? 25 : 22
            let weight: NSFont.Weight = line.hasPrefix("#") ? .semibold : .regular
            drawText(line, in: NSRect(x: editor.minX + 78, y: cursorY, width: editor.width - 156, height: 34), size: fontSize, weight: weight, color: lineColor, monospaced: !line.hasPrefix("#"))
            cursorY -= 42
        }
    }
    try writePNG(screenshot, to: screenshotOutputURL.appendingPathComponent(filename))
}

func drawLockScreenshot() throws {
    let screenshot = image(width: 2880, height: 1800) { bounds in
        NSGradient(colors: [color("EAF2F5"), color("F3EDF9")])!.draw(in: bounds, angle: 135)
        let frame = NSRect(x: 160, y: 120, width: 2560, height: 1560)
        drawWindowChrome(frame)
        rounded(NSRect(x: frame.midX - 390, y: frame.midY - 260, width: 780, height: 520), radius: 28, fill: color("FFFFFF"), stroke: color("D6DEE8"), lineWidth: 2)
        drawText("Encrypted Vault", in: NSRect(x: frame.midX - 300, y: frame.midY + 112, width: 600, height: 50), size: 42, weight: .semibold, color: color("1E293B"), alignment: .center)
        drawText("Folder: ~/.qmacs", in: NSRect(x: frame.midX - 300, y: frame.midY + 68, width: 600, height: 34), size: 24, color: color("667085"), alignment: .center)
        drawText("File: vault.qmacs", in: NSRect(x: frame.midX - 300, y: frame.midY + 32, width: 600, height: 34), size: 22, color: color("667085"), alignment: .center)
        rounded(NSRect(x: frame.midX - 230, y: frame.midY - 52, width: 460, height: 58), radius: 10, fill: color("F7F9FC"), stroke: color("CBD5E1"))
        drawText("Master Password", in: NSRect(x: frame.midX - 208, y: frame.midY - 35, width: 300, height: 24), size: 20, color: color("8A94A6"))
        rounded(NSRect(x: frame.midX - 230, y: frame.midY - 132, width: 216, height: 58), radius: 12, fill: color("2962FF"))
        drawText("Unlock Vault", in: NSRect(x: frame.midX - 230, y: frame.midY - 114, width: 216, height: 26), size: 22, weight: .semibold, color: color("FFFFFF"), alignment: .center)
        rounded(NSRect(x: frame.midX + 14, y: frame.midY - 132, width: 216, height: 58), radius: 12, fill: color("E8F7F4"), stroke: color("B8E2DA"))
        drawText("Create Vault", in: NSRect(x: frame.midX + 14, y: frame.midY - 114, width: 216, height: 26), size: 22, weight: .semibold, color: color("176458"), alignment: .center)
        drawText("Strong password + TOTP or security key MFA.", in: NSRect(x: frame.midX - 310, y: frame.midY - 194, width: 620, height: 26), size: 21, color: color("667085"), alignment: .center)
        drawText("File buffers stay editable outside the vault.", in: NSRect(x: frame.midX - 310, y: frame.midY - 230, width: 620, height: 26), size: 19, color: color("667085"), alignment: .center)
    }
    try writePNG(screenshot, to: screenshotOutputURL.appendingPathComponent("mac-04-lock-screen.png"))
}

func drawSettingsScreenshot() throws {
    let screenshot = image(width: 2880, height: 1800) { bounds in
        NSGradient(colors: [color("F2F5F8"), color("ECEFF6")])!.draw(in: bounds, angle: 90)
        let frame = NSRect(x: 160, y: 120, width: 2560, height: 1560)
        drawWindowChrome(frame)
        rounded(NSRect(x: frame.midX - 520, y: frame.midY - 430, width: 1040, height: 860), radius: 28, fill: color("FFFFFF"), stroke: color("D6DEE8"), lineWidth: 2)
        drawText("Settings", in: NSRect(x: frame.midX - 440, y: frame.midY + 318, width: 880, height: 44), size: 38, weight: .semibold, color: color("1E293B"))

        rounded(NSRect(x: frame.midX - 440, y: frame.midY + 244, width: 190, height: 48), radius: 12, fill: color("E8F7F4"), stroke: color("B8E2DA"))
        drawText("Appearance", in: NSRect(x: frame.midX - 416, y: frame.midY + 258, width: 142, height: 24), size: 20, weight: .semibold, color: color("176458"), alignment: .center)
        rounded(NSRect(x: frame.midX - 236, y: frame.midY + 244, width: 156, height: 48), radius: 12, fill: color("F7F9FC"), stroke: color("E2E8F0"))
        drawText("Security", in: NSRect(x: frame.midX - 212, y: frame.midY + 258, width: 108, height: 24), size: 20, weight: .medium, color: color("667085"), alignment: .center)

        let rows = [
            ("Theme", "Q-Macs"),
            ("Syntax", "Auto -> RQmod"),
            ("Vault folder", "~/.qmacs"),
            ("Vault file", "vault.qmacs"),
            ("Password", "Encrypted verifier"),
            ("Strength", "Enforced"),
            ("MFA", "TOTP / Security Key"),
            ("Rotations", "0"),
            ("PQC-only sync", "On"),
            ("KDF", "Argon2id")
        ]
        for (index, row) in rows.enumerated() {
            let y = frame.midY + 170 - CGFloat(index) * 64
            rounded(NSRect(x: frame.midX - 440, y: y, width: 880, height: 66), radius: 10, fill: color("F7F9FC"), stroke: color("E2E8F0"))
            drawText(row.0, in: NSRect(x: frame.midX - 410, y: y + 20, width: 400, height: 28), size: 22, color: color("1F2937"))
            drawText(row.1, in: NSRect(x: frame.midX + 60, y: y + 20, width: 350, height: 28), size: 22, weight: .medium, color: color("475467"), alignment: .right)

            if row.0 == "Theme" {
                for (swatchIndex, swatchColor) in ["1C1C1C", "282828", "8CD0D3", "6FB86F", "F0DFAF", "CC9393"].enumerated() {
                    color(swatchColor).setFill()
                    NSBezierPath(ovalIn: NSRect(x: frame.midX + 16 + CGFloat(swatchIndex) * 28, y: y + 24, width: 18, height: 18)).fill()
                }
            }
        }
    }
    try writePNG(screenshot, to: screenshotOutputURL.appendingPathComponent("mac-05-settings.png"))
}

let icon1024 = appIcon(size: 1024)
try writePNG(icon1024, to: iconOutputURL.appendingPathComponent("AppIcon-1024.png"))

let iconFiles: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, size) in iconFiles {
    try writePNG(appIcon(size: size), to: iconsetURL.appendingPathComponent(filename))
}

try drawEditorScreenshot(
    title: "Mobilization Readiness",
    subtitle: "Offline-first encrypted buffers for high-stakes notes.",
    bodyLines: [
        "# Mobilization Readiness",
        "- Keep local copies of operational notes.",
        "- Prefer offline workflows during communications loss.",
        "- Treat sync as opaque ciphertext transport only.",
        "",
        "Vault: encrypted",
        "KDF: Argon2id",
        "Cipher: XChaCha20-Poly1305"
    ],
    badges: ["XChaCha20", "Argon2id", "Snapshot ready"],
    selected: "Mobilization Readiness",
    inspectorMode: "vault",
    filename: "mac-01-editor.png"
)

try drawEditorScreenshot(
    title: "Crypto Dashboard",
    subtitle: "Security posture and cryptographic gates in one workspace.",
    bodyLines: [
        "# Cryptographic Posture",
        "Symmetric encryption and KDF paths are active in Rust.",
        "PQC exchange and signature gates are explicit surfaces.",
        "",
        "KEM: Hybrid X25519 + ML-KEM interface reserved",
        "Signatures: ML-DSA verification gate reserved",
        "Storage: encrypted local vault active"
    ],
    badges: ["PQC-ready", "ML-KEM gate", "ML-DSA gate"],
    selected: "Crypto Dashboard",
    inspectorMode: "vault",
    filename: "mac-02-crypto-dashboard.png"
)

try drawEditorScreenshot(
    title: "Lisp Scratch",
    subtitle: "Programmable buffer queries without sending data off device.",
    bodyLines: [
        "# Lisp Scratch",
        "(count-buffers)",
        "(find-tag \"pqc\")",
        "(word-count)",
        "",
        "Output:",
        "Crypto Dashboard",
        "Encrypted Sync Plan"
    ],
    badges: ["Embedded Lisp", "Offline", "Indexed buffers"],
    selected: "Lisp Scratch",
    inspectorMode: "lisp",
    filename: "mac-03-lisp-workflows.png"
)

try drawLockScreenshot()
try drawSettingsScreenshot()

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", resourcesURL.appendingPathComponent("AppIcon.icns").path]
try process.run()
process.waitUntilExit()
if process.terminationStatus != 0 {
    throw NSError(domain: "QMacsAssetGeneration", code: Int(process.terminationStatus))
}

print("Generated App Store assets in \(appStoreURL.path)")
