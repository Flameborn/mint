import Foundation

/// A colour as the program set it. Palette entries stay entries, so they can be named
/// ("red") and themed; `.standard` is the terminal's own text or background colour.
public enum ScreenColor: Hashable, Sendable {
    case standard
    case palette(UInt8)
    case rgb(UInt8, UInt8, UInt8)
}

public struct ScreenStyle: Hashable, Sendable {
    public struct Flags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        public static let bold = Flags(rawValue: 1 << 0)
        public static let italic = Flags(rawValue: 1 << 1)
        public static let faint = Flags(rawValue: 1 << 2)
        public static let blink = Flags(rawValue: 1 << 3)
        public static let inverse = Flags(rawValue: 1 << 4)
        public static let invisible = Flags(rawValue: 1 << 5)
        public static let strikethrough = Flags(rawValue: 1 << 6)
        public static let overline = Flags(rawValue: 1 << 7)
        public static let underline = Flags(rawValue: 1 << 8)
    }

    public var text: ScreenColor
    public var background: ScreenColor
    public var flags: Flags

    public init(text: ScreenColor = .standard, background: ScreenColor = .standard, flags: Flags = []) {
        self.text = text
        self.background = background
        self.flags = flags
    }

    public static let plain = ScreenStyle()

    /// Drawn on something other than the normal background: how programs show a chosen item.
    public var isHighlighted: Bool { flags.contains(.inverse) || background != .standard }
}

/// What the shell said a cell is (OSC 133).
public enum ScreenContent: UInt8, Sendable {
    case output, input, prompt
}

public struct ScreenCell: Hashable, Sendable {
    /// The character; empty for a cell nothing was written to and for the second half of a wide one.
    public var text: String
    public var isWideTail: Bool
    public var style: ScreenStyle
    public var content: ScreenContent

    public init(_ text: String = "", isWideTail: Bool = false, style: ScreenStyle = .plain, content: ScreenContent = .output) {
        self.text = text
        self.isWideTail = isWideTail
        self.style = style
        self.content = content
    }
}

public struct ScreenRow: Hashable, Sendable {
    public var cells: [ScreenCell]
    /// The line goes on in the next row, because it was too long and not because it ended.
    public var wraps: Bool

    public init(cells: [ScreenCell], wraps: Bool = false) {
        self.cells = cells
        self.wraps = wraps
    }

    /// The row's text from `start` up to `end`, empty cells as spaces.
    public func text(from start: Int = 0, to end: Int? = nil) -> String {
        let end = min(end ?? cells.count, cells.count)
        guard start < end else { return "" }
        var result = ""
        for cell in cells[max(0, start)..<end] where !cell.isWideTail { result += cell.text.isEmpty ? " " : cell.text }
        return result
    }

    public var trimmedText: String { text().trimmingTrailingSpaces }
    public var isBlank: Bool { cells.allSatisfy { $0.text.isEmpty || $0.text == " " } }
}

/// The visible screen at one moment (always the live part, wherever the view is scrolled).
public struct ScreenSnapshot: Sendable, Equatable {
    public var rows: [ScreenRow]
    public var cursorRow: Int
    public var cursorColumn: Int
    public var isAlternate: Bool
    /// Programs hide the cursor when it says nothing about where the user is.
    public var cursorIsVisible: Bool

    public init(rows: [ScreenRow], cursorRow: Int, cursorColumn: Int, isAlternate: Bool = false, cursorIsVisible: Bool = true) {
        self.rows = rows
        self.cursorRow = cursorRow
        self.cursorColumn = cursorColumn
        self.isAlternate = isAlternate
        self.cursorIsVisible = cursorIsVisible
    }
}

extension ScreenSnapshot {
    /// The background most of the screen has. Themes of Neovim and others set their own on every
    /// cell, which then highlights nothing.
    public var plainBackground: ScreenColor {
        var counts: [ScreenColor: Int] = [:], total = 0
        for row in rows {
            total += row.cells.count
            for cell in row.cells where cell.style.background != .standard { counts[cell.style.background, default: 0] += 1 }
        }
        return counts.first { $0.value * 2 > total }?.key ?? .standard
    }
}

extension ScreenStyle {
    /// Highlighted on a screen with this plain background.
    public func isHighlighted(on plain: ScreenColor) -> Bool { isHighlighted && (flags.contains(.inverse) || background != plain) }
}

extension String {
    public var trimmingTrailingSpaces: String {
        var view = Substring(self)
        while let last = view.last, last == " " { view.removeLast() }
        return String(view)
    }
}

extension ScreenRow {
    /// The cell where the character with this number in `text()` stands.
    public func column(ofCharacter index: Int) -> Int {
        var left = index
        for (column, cell) in cells.enumerated() where !cell.isWideTail {
            let count = cell.text.isEmpty ? 1 : cell.text.count
            if left < count { return column }
            left -= count
        }
        return max(0, cells.count - 1)
    }
}
