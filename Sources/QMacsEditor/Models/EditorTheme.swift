import SwiftUI

struct EditorTheme: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var isDark: Bool
    var background: String
    var foreground: String
    var secondary: String
    var accent: String
    var keyword: String
    var type: String
    var string: String
    var number: String
    var warning: String
    var selection: String

    var backgroundColor: Color { Color(hex: background, fallback: .black) }
    var foregroundColor: Color { Color(hex: foreground, fallback: .primary) }
    var secondaryColor: Color { Color(hex: secondary, fallback: .secondary) }
    var accentColor: Color { Color(hex: accent, fallback: .accentColor) }
    var keywordColor: Color { Color(hex: keyword, fallback: accentColor) }
    var typeColor: Color { Color(hex: type, fallback: accentColor) }
    var stringColor: Color { Color(hex: string, fallback: .green) }
    var numberColor: Color { Color(hex: number, fallback: .orange) }
    var warningColor: Color { Color(hex: warning, fallback: .red) }
    var selectionColor: Color { Color(hex: selection, fallback: .gray) }

    var signature: String {
        [
            id,
            background,
            foreground,
            secondary,
            accent,
            keyword,
            type,
            string,
            number,
            warning,
            selection
        ].joined(separator: "|")
    }

    var preferredColorScheme: ColorScheme {
        isDark ? .dark : .light
    }

    func color(for role: SyntaxToken.Role) -> Color {
        switch role {
        case .plain:
            foregroundColor
        case .keyword:
            keywordColor
        case .type:
            typeColor
        case .string:
            stringColor
        case .number:
            numberColor
        case .warning:
            warningColor
        }
    }

    static let light = EditorTheme(
        id: "light",
        name: "Light",
        isDark: false,
        background: "#fffdf6",
        foreground: "#17212f",
        secondary: "#667085",
        accent: "#195f66",
        keyword: "#0f766e",
        type: "#6d3fb8",
        string: "#247a3b",
        number: "#9a5c00",
        warning: "#b42318",
        selection: "#d7ebe9"
    )

    static let dark = EditorTheme(
        id: "dark",
        name: "Dark",
        isDark: true,
        background: "#101820",
        foreground: "#e7eef3",
        secondary: "#a8b3bd",
        accent: "#76f4df",
        keyword: "#76f4df",
        type: "#c8a5ff",
        string: "#a9e879",
        number: "#f5c76b",
        warning: "#ff8a80",
        selection: "#253847"
    )

    static let qMacs = EditorTheme(
        id: "q-macs",
        name: "Q-Macs",
        isDark: true,
        background: "#1c1c1c",
        foreground: "#d0d0d0",
        secondary: "#dcdccc",
        accent: "#8cd0d3",
        keyword: "#93e0e3",
        type: "#6fb86f",
        string: "#f0dfaf",
        number: "#7cb8bb",
        warning: "#cc9393",
        selection: "#2f2f2f"
    )

    static let builtIns = [light, dark, qMacs]

    static let customTemplate = """
    {
      "id": "custom-field-kit",
      "name": "Custom Field Kit",
      "isDark": true,
      "background": "#14171a",
      "foreground": "#e9eef2",
      "secondary": "#a7b1ba",
      "accent": "#5fd3bc",
      "keyword": "#8cd0d3",
      "type": "#7f9f7f",
      "string": "#f0dfaf",
      "number": "#93e0e3",
      "warning": "#cc9393",
      "selection": "#2f2f2f"
    }
    """
}
