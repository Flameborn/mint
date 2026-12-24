import Foundation
import MintCore

/// The line the cursor is on, joined when it wraps, split into what was typed and the shell's
/// suggestion after it.
public struct InputLine: Equatable, Sendable {
    /// One string per character.
    public var characters: [String] = []
    public var cursor = 0
    public var suggestion = ""
    /// Rows of the snapshot the line takes.
    public var rows: Range<Int> = 0..<0
    /// The shell marked it as a command being typed.
    public var isMarked = false

    public var text: String { characters.joined() }

    /// With shell integration only the typed command; without it the whole line, prompt included.
    public init(_ screen: ScreenSnapshot, suggestionStyles: Set<ScreenStyle> = []) {
        guard screen.rows.indices.contains(screen.cursorRow) else { return }
        var first = screen.cursorRow, last = screen.cursorRow
        while first > 0, screen.rows[first - 1].wraps { first -= 1 }
        while last + 1 < screen.rows.count, screen.rows[last].wraps { last += 1 }
        rows = first..<last + 1

        var cells: [ScreenCell] = [], cursorCell = 0
        for row in rows {
            if row == screen.cursorRow { cursorCell = cells.count + screen.cursorColumn }
            cells += screen.rows[row].cells
        }
        isMarked = cells.contains { $0.content != .output }
        var start = 0
        if isMarked { start = cells.firstIndex { $0.content == .input } ?? min(cursorCell, cells.count) }
        var end = cells.lastIndex { !$0.text.isEmpty && $0.content != .prompt }.map { $0 + 1 } ?? 0
        // Spaces the cursor has passed were typed; others are padding.
        while end > max(start, cursorCell), cells[end - 1].text == " " { end -= 1 }
        // A right-hand prompt is marked as input too, but cells nothing was written to lie between.
        if isMarked {
            func isUnwritten(_ i: Int) -> Bool { cells[i].text.isEmpty && !cells[i].isWideTail }
            var gap = max(start, cursorCell)
            while gap + 1 < end, !(isUnwritten(gap) && isUnwritten(gap + 1)) { gap += 1 }
            if gap + 1 < end { end = gap }
        }
        // Before anything is typed, the input starts at the cursor, behind the prompt.
        end = max(end, min(cursorCell, cells.count))
        start = min(start, end)

        var suggestionStart = end
        if cursorCell < end, let style = cells[end - 1].text == " " ? cells[..<end].last(where: { !$0.text.isEmpty && $0.text != " " })?.style : cells[end - 1].style,
           style.looksLikeSuggestion || suggestionStyles.contains(style) {
            while suggestionStart > max(cursorCell, start), cells[suggestionStart - 1].style == style || cells[suggestionStart - 1].isWideTail { suggestionStart -= 1 }
        }
        func strings(_ range: Range<Int>) -> [String] { cells[range].filter { !$0.isWideTail }.map { $0.text.isEmpty ? " " : $0.text } }
        characters = strings(start..<max(start, suggestionStart))
        suggestion = strings(max(start, suggestionStart)..<end).joined().trimmingTrailingSpaces
        cursor = strings(start..<cursorCell.clamped(to: start...max(start, suggestionStart))).count
    }

    public var characterAtCursor: String? { cursor < characters.count ? characters[cursor] : nil }

    public var wordAtCursor: String {
        var start = cursor, end = cursor
        while start > 0, start <= characters.count, characters[start - 1] != " " { start -= 1 }
        while end < characters.count, characters[end] != " " { end += 1 }
        return start < end ? characters[start..<end].joined() : ""
    }

    /// The word that ends right before the cursor or the separators before it.
    public var wordBeforeCursor: String {
        var end = min(cursor, characters.count)
        func isWord(_ s: String) -> Bool { s.first.map { $0.isLetter || $0.isNumber } ?? false }
        while end > 0, !isWord(characters[end - 1]) { end -= 1 }
        var start = end
        while start > 0, isWord(characters[start - 1]) { start -= 1 }
        return characters[start..<end].joined()
    }
}

extension ScreenStyle {
    /// Grey or faint, how shells show a suggestion (Fish and zsh-autosuggestions use palette 8).
    var looksLikeSuggestion: Bool {
        guard background == .standard, !flags.contains(.inverse) else { return false }
        if flags.contains(.faint) { return true }
        switch text {
        case .palette(let n): return n == 8 || (235...248).contains(n)
        case .rgb(let r, let g, let b):
            let values = [Int(r), Int(g), Int(b)]
            return values.max()! - values.min()! < 40 && (60...180).contains(values.max()!)
        case .standard: return false
        }
    }
}
