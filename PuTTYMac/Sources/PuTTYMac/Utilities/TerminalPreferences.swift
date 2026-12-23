import AppKit
import CoreText

enum TerminalPreferences {
    static let fontNameKey = "terminalFontName"
    static let fontSizeKey = "terminalFontSize"
    static let backgroundOpacityKey = "terminalBackgroundOpacity"

    static let bundledFontsRegistered: Void = {
        guard let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") else { return }
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    static func registerBundledFonts() {
        _ = bundledFontsRegistered
    }

    static let defaultFontName: String = {
        registerBundledFonts()
        if NSFont(name: "MesloLGS NF", size: 13) != nil {
            return "MesloLGS NF"
        }
        if NSFont(name: "Hack-Regular", size: 13) != nil {
            return "Hack-Regular"
        }
        return "Menlo"
    }()

    static let defaultFontSize = 13.0

    static var fontName: String {
        let value = UserDefaults.standard.string(forKey: fontNameKey) ?? defaultFontName
        return value.isEmpty ? defaultFontName : value
    }

    static var fontSize: Double {
        let value = UserDefaults.standard.double(forKey: fontSizeKey)
        return value > 0 ? value : defaultFontSize
    }

    static var font: NSFont {
        registerBundledFonts()
        return NSFont(name: fontName, size: fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }

    static var backgroundOpacity: Double {
        let value = UserDefaults.standard.object(forKey: backgroundOpacityKey) as? Double ?? 1.0
        return min(1.0, max(0.3, value))
    }
}
