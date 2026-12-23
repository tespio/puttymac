import AppKit
import SwiftUI

struct TerminalSettingsView: View {
    @AppStorage(TerminalPreferences.fontNameKey) private var fontName = TerminalPreferences.defaultFontName
    @AppStorage(TerminalPreferences.fontSizeKey) private var fontSize = TerminalPreferences.defaultFontSize
    @AppStorage(TerminalTheme.key) private var themeName = TerminalTheme.all[0].name
    @AppStorage(TerminalPreferences.backgroundOpacityKey) private var backgroundOpacity = 1.0

    private var theme: TerminalTheme {
        TerminalTheme.named(themeName)
    }

    var body: some View {
        Form {
            Section("Theme") {
                Picker("Theme", selection: $themeName) {
                    ForEach(TerminalTheme.all) { option in
                        Text(option.name).tag(option.name)
                    }
                }
                Text("Themes apply to new terminal windows. Built-in themes include PuTTYMac, Solarized, Dracula, Nord, Gruvbox, One Dark and Monokai.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Font") {
                Picker("Font", selection: $fontName) {
                    ForEach(TerminalFontCatalog.available, id: \.self) { name in
                        Text(TerminalFontCatalog.displayName(for: name))
                            .font(.custom(name, size: 13))
                            .tag(name)
                    }
                }
                Stepper("Font size: \(Int(fontSize)) pt", value: $fontSize, in: 10...24, step: 1)
                Text("The list includes installed monospaced fonts and the bundled Hack font (MIT, Source Foundry).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Window") {
                Slider(value: $backgroundOpacity, in: 0.3...1.0, step: 0.05) {
                    Text("Background opacity")
                } minimumValueLabel: {
                    Text("30%")
                } maximumValueLabel: {
                    Text("100%")
                }
                Text("Background opacity: \(Int(backgroundOpacity * 100))%. Lower values let the desktop show through the terminal window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Preview") {
                TerminalThemePreview(
                    theme: theme,
                    fontName: fontName,
                    fontSize: fontSize,
                    backgroundOpacity: backgroundOpacity
                )
            }

            Section {
                Button("Reset to Defaults") {
                    fontName = TerminalPreferences.defaultFontName
                    fontSize = TerminalPreferences.defaultFontSize
                    themeName = TerminalTheme.all[0].name
                    backgroundOpacity = 1.0
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 640, height: 680)
        .padding(16)
    }
}

private struct TerminalThemePreview: View {
    let theme: TerminalTheme
    let fontName: String
    let fontSize: Double
    let backgroundOpacity: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("> ssh alice@server.example.com")
                .foregroundStyle(Color(nsColor: theme.foregroundColor))
            Text("alice@server:~$ git status")
                .foregroundStyle(Color(nsColor: theme.ansiColors[2]))
            HStack(spacing: 6) {
                ForEach(Array(theme.ansiColors.enumerated()), id: \.offset) { _, color in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(nsColor: color))
                        .frame(width: 18, height: 18)
                }
            }
        }
        .font(.custom(fontName, size: fontSize))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(colors: [.blue.opacity(0.35), .purple.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Color(nsColor: theme.backgroundColor).opacity(backgroundOpacity)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.25)))
    }
}
