import Foundation

/// The colours of the terminal, as 0xRRGGBB.
public struct TerminalTheme: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var text: UInt32
    public var background: UInt32
    public var cursor: UInt32?
    /// The 16 colours programs ask for by number; empty for the engine's own.
    public var palette: [UInt32]

    public init(id: String, name: String, text: UInt32, background: UInt32, cursor: UInt32? = nil, palette: [UInt32] = []) {
        self.id = id
        self.name = name
        self.text = text
        self.background = background
        self.cursor = cursor
        self.palette = palette
    }

    public static let standardLight = TerminalTheme(id: "mint-light", name: "Mint Light", text: 0x141414, background: 0xFFFFFF)
    public static let standardDark = TerminalTheme(id: "mint-dark", name: "Mint Dark", text: 0xE6E6E6, background: 0x141414)
    private static let solarized: [UInt32] = [0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
                                              0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3]
    public static let builtIn = [
        standardLight, standardDark,
        TerminalTheme(id: "contrast-light", name: "High Contrast Light", text: 0x000000, background: 0xFFFFFF,
                      palette: [0x000000, 0x9B0000, 0x005000, 0x5A4000, 0x0000B0, 0x7A007A, 0x005560, 0x4A4A4A,
                                0x333333, 0xB00000, 0x006000, 0x6A4A00, 0x0000E0, 0x900090, 0x006070, 0x000000]),
        TerminalTheme(id: "contrast-dark", name: "High Contrast Dark", text: 0xFFFFFF, background: 0x000000, cursor: 0xFFFF00,
                      palette: [0x000000, 0xFF8080, 0x60FF60, 0xFFFF40, 0x90B8FF, 0xFF90FF, 0x40FFFF, 0xE0E0E0,
                                0xA8A8A8, 0xFFA0A0, 0x90FF90, 0xFFFF90, 0xB0D0FF, 0xFFB0FF, 0x90FFFF, 0xFFFFFF]),
        TerminalTheme(id: "solarized-light", name: "Solarized Light", text: 0x657B83, background: 0xFDF6E3, palette: solarized),
        TerminalTheme(id: "solarized-dark", name: "Solarized Dark", text: 0x839496, background: 0x002B36, palette: solarized),
    ]

    /// A colour file of iTerm2 (.itermcolors); nil when it is none.
    public init?(iTerm data: Data, name: String) {
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        func color(_ key: String) -> UInt32? {
            guard let parts = list[key + " Color"] as? [String: Any] else { return nil }
            var result: UInt32 = 0
            for part in ["Red", "Green", "Blue"] {
                guard let value = (parts[part + " Component"] as? NSNumber)?.doubleValue, value.isFinite else { return nil }
                result = result << 8 | UInt32((value.clamped(to: 0...1) * 255).rounded())
            }
            return result
        }
        guard let text = color("Foreground"), let background = color("Background") else { return nil }
        let palette = (0..<16).compactMap { color("Ansi \($0)") }
        self.init(id: UUID().uuidString, name: name, text: text, background: background, cursor: color("Cursor"), palette: palette.count == 16 ? palette : [])
    }
}

extension MintSettings {
    public var themes: [TerminalTheme] { TerminalTheme.builtIn + customThemes }

    public func theme(dark: Bool) -> TerminalTheme {
        let id = dark ? themeDark : themeLight
        return themes.first { $0.id == id } ?? (dark ? .standardDark : .standardLight)
    }
}
