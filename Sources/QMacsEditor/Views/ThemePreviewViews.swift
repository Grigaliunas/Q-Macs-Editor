import SwiftUI

struct ThemeSwatchStrip: View {
    let theme: EditorTheme

    var body: some View {
        HStack(spacing: 6) {
            ThemeSwatch(color: theme.backgroundColor, label: "Background")
            ThemeSwatch(color: theme.foregroundColor, label: "Text")
            ThemeSwatch(color: theme.accentColor, label: "Accent")
            ThemeSwatch(color: theme.keywordColor, label: "Keyword")
            ThemeSwatch(color: theme.typeColor, label: "Type")
            ThemeSwatch(color: theme.stringColor, label: "String")
            ThemeSwatch(color: theme.warningColor, label: "Warning")
        }
    }
}

struct SyntaxSampleLine: View {
    let profile: SyntaxProfile
    let theme: EditorTheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(profile.sample) { token in
                Text(token.value)
                    .foregroundStyle(theme.color(for: token.role))
            }
        }
        .font(.system(.caption, design: .monospaced))
        .lineLimit(1)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.selectionColor.opacity(0.72), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct ThemeSwatch: View {
    let color: Color
    let label: String

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 16, height: 16)
            .overlay {
                Circle()
                    .stroke(.primary.opacity(0.16), lineWidth: 1)
            }
            .help(label)
    }
}
