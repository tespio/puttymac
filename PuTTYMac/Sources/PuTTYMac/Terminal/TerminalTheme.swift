import AppKit
import SwiftTerm

struct TerminalTheme: Identifiable, Hashable {
    let name: String
    let background: String
    let foreground: String
    let cursor: String
    let ansi: [String]

    var id: String { name }

    static let key = "terminalThemeName"

    static let all: [TerminalTheme] = [
        TerminalTheme(
            name: "PuTTYMac Dark",
            background: "#0B1220", foreground: "#D8E1E8", cursor: "#FFD76A",
            ansi: ["#1B263B", "#E06C75", "#98C379", "#E5C07B", "#61AFEF", "#C678DD", "#56B6C2", "#ABB2BF",
                   "#5C6370", "#FF7B86", "#B5E890", "#FFD76A", "#7CC7FF", "#D99BFF", "#6FE3E1", "#F5F7FA"]
        ),
        TerminalTheme(
            name: "PuTTYMac Light",
            background: "#F7F9FC", foreground: "#1F2933", cursor: "#0A6A77",
            ansi: ["#1F2933", "#C0392B", "#2E7D32", "#B7791F", "#1A73E8", "#8E44AD", "#00838F", "#D9E2EC",
                   "#52606D", "#E74C3C", "#43A047", "#D69E2E", "#4A90E2", "#9B59B6", "#00ACC1", "#1F2933"]
        ),
        TerminalTheme(
            name: "Solarized Dark",
            background: "#002B36", foreground: "#839496", cursor: "#93A1A1",
            ansi: ["#073642", "#DC322F", "#859900", "#B58900", "#268BD2", "#D33682", "#2AA198", "#EEE8D5",
                   "#002B36", "#CB4B16", "#586E75", "#657B83", "#839496", "#6C71C4", "#93A1A1", "#FDF6E3"]
        ),
        TerminalTheme(
            name: "Solarized Light",
            background: "#FDF6E3", foreground: "#657B83", cursor: "#586E75",
            ansi: ["#EEE8D5", "#DC322F", "#859900", "#B58900", "#268BD2", "#D33682", "#2AA198", "#073642",
                   "#FDF6E3", "#CB4B16", "#93A1A1", "#839496", "#657B83", "#6C71C4", "#586E75", "#002B36"]
        ),
        TerminalTheme(
            name: "Dracula",
            background: "#282A36", foreground: "#F8F8F2", cursor: "#F8F8F2",
            ansi: ["#21222C", "#FF5555", "#50FA7B", "#F1FA8C", "#BD93F9", "#FF79C6", "#8BE9FD", "#F8F8F2",
                   "#6272A4", "#FF6E6E", "#69FF94", "#FFFFA5", "#D6ACFF", "#FF92DF", "#A4FFFF", "#FFFFFF"]
        ),
        TerminalTheme(
            name: "Nord",
            background: "#2E3440", foreground: "#D8DEE9", cursor: "#D8DEE9",
            ansi: ["#3B4252", "#BF616A", "#A3BE8C", "#EBCB8B", "#81A1C1", "#B48EAD", "#88C0D0", "#E5E9F0",
                   "#4C566A", "#BF616A", "#A3BE8C", "#EBCB8B", "#81A1C1", "#B48EAD", "#8FBCBB", "#ECEFF4"]
        ),
        TerminalTheme(
            name: "Gruvbox Dark",
            background: "#282828", foreground: "#EBDBB2", cursor: "#FABD2F",
            ansi: ["#282828", "#CC241D", "#98971A", "#D79921", "#458588", "#B16286", "#689D6A", "#A89984",
                   "#928374", "#FB4934", "#B8BB26", "#FABD2F", "#83A598", "#D3869B", "#8EC07C", "#EBDBB2"]
        ),
        TerminalTheme(
            name: "One Dark",
            background: "#282C34", foreground: "#ABB2BF", cursor: "#528BFF",
            ansi: ["#282C34", "#E06C75", "#98C379", "#E5C07B", "#61AFEF", "#C678DD", "#56B6C2", "#ABB2BF",
                   "#5C6370", "#E06C75", "#98C379", "#E5C07B", "#61AFEF", "#C678DD", "#56B6C2", "#FFFFFF"]
        ),
        TerminalTheme(
            name: "Monokai",
            background: "#272822", foreground: "#F8F8F2", cursor: "#F8F8F0",
            ansi: ["#272822", "#F92672", "#A6E22E", "#F4BF75", "#66D9EF", "#AE81FF", "#A1EFE4", "#F8F8F2",
                   "#75715E", "#F92672", "#A6E22E", "#F4BF75", "#66D9EF", "#AE81FF", "#A1EFE4", "#F9F8F5"]
        )
    ]

    static var current: TerminalTheme {
        let value = UserDefaults.standard.string(forKey: key) ?? ""
        return all.first { $0.name == value } ?? all[0]
    }

    static func named(_ name: String) -> TerminalTheme {
        all.first { $0.name == name } ?? all[0]
    }

    var backgroundColor: NSColor { NSColor(terminalHex: background) }
    var foregroundColor: NSColor { NSColor(terminalHex: foreground) }
    var cursorColor: NSColor { NSColor(terminalHex: cursor) }
    var ansiColors: [NSColor] { ansi.map { NSColor(terminalHex: $0) } }

    @MainActor
    func apply(to terminal: LocalProcessTerminalView) {
        terminal.nativeBackgroundColor = backgroundColor
        terminal.nativeForegroundColor = foregroundColor
        terminal.caretColor = cursorColor
        terminal.installColors(ansi.map { value in
            let rgb = NSColor(terminalHex: value)
            return SwiftTerm.Color(
                red8: UInt16(round(rgb.redComponent * 255)),
                green8: UInt16(round(rgb.greenComponent * 255)),
                blue8: UInt16(round(rgb.blueComponent * 255))
            )
        })
    }
}

private extension NSColor {
    convenience init(terminalHex: String) {
        let value = terminalHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var number: UInt64 = 0
        Scanner(string: value).scanHexInt64(&number)
        let red = CGFloat((number >> 16) & 0xFF) / 255
        let green = CGFloat((number >> 8) & 0xFF) / 255
        let blue = CGFloat(number & 0xFF) / 255
        self.init(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}
