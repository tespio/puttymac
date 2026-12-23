import AppKit
import CoreText

enum TerminalFontCatalog {
    static var available: [String] {
        TerminalPreferences.registerBundledFonts()
        var names = Set(NSFontManager.shared.availableFonts)
        names = names.filter { name in
            guard let font = NSFont(name: name, size: 13) else { return false }
            return font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        }
        for bundled in ["Hack-Regular", "Hack-Bold", "Hack-Italic"] where NSFont(name: bundled, size: 13) != nil {
            names.insert(bundled)
        }
        names.insert(TerminalPreferences.defaultFontName)
        names.insert(TerminalPreferences.fontName)
        return names.sorted { displayName(for: $0).localizedCaseInsensitiveCompare(displayName(for: $1)) == .orderedAscending }
    }

    static func displayName(for postScriptName: String) -> String {
        guard let font = NSFont(name: postScriptName, size: 13) else { return postScriptName }
        if font.familyName == "Hack" {
            return "Hack — \(font.fontName.replacingOccurrences(of: "Hack-", with: ""))"
        }
        return font.familyName ?? postScriptName
    }
}
