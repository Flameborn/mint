import Foundation
import MintCore
import MintTerminal

/// Reads the screen and everything above it without moving the program's cursor. It stays with
/// its text while the terminal scrolls.
@MainActor
public final class ReviewCursor {
    private let engine: TerminalEngine
    private var mark: TextMark?
    /// Where a selection was started.
    private var anchor: TextMark?
    public var settings: MintSettings

    public init(engine: TerminalEngine, settings: MintSettings = MintSettings()) {
        self.engine = engine
        self.settings = settings
    }

    public var position: ScreenPosition { mark.flatMap(engine.position) ?? engine.cursor }

    /// Back to the program's cursor, which the review cursor follows until it is moved again.
    public func reset() {
        if let mark { engine.release(mark) }
        mark = nil
    }

    private func move(to position: ScreenPosition) {
        let new = engine.mark(position)
        if let mark { engine.release(mark) }
        mark = new
    }

    private func row(_ index: Int) -> ScreenRow { engine.rows(index..<index + 1).first ?? ScreenRow(cells: []) }
    private var lastRow: Int {
        // Rows below the cursor that nothing was written to are not there for the reader.
        let total = engine.totalRows, cursor = engine.cursor.row
        let below = engine.rows(cursor..<total)
        return cursor + (below.lastIndex { !$0.isBlank } ?? 0)
    }

    // MARK: Reading. Each returns what to say.

    private func say(_ row: ScreenRow) -> String {
        let text = SpokenText(settings).line(row.trimmedText)
        return text.isEmpty ? "blank" : text
    }

    public func line() -> String { say(row(position.row)) }

    public func moveLine(_ delta: Int) -> String {
        let target = position.row + delta
        if target < 0 { return "Top, " + line() }
        if target > lastRow { return "Bottom, " + line() }
        move(to: ScreenPosition(row: target, column: 0))
        return line()
    }

    /// A page is what the window shows, less one line to keep the thread.
    public func movePage(_ direction: Int) -> String {
        let page = max(1, engine.visibleRows.count - 1), last = lastRow, old = position.row
        let target = (old + direction * page).clamped(to: 0...last)
        move(to: ScreenPosition(row: target, column: 0))
        return (target == old ? (direction < 0 ? "Top, " : "Bottom, ") : "") + line()
    }

    public func moveToTop() -> String {
        move(to: ScreenPosition(row: 0, column: 0))
        return line()
    }

    public func moveToBottom() -> String {
        move(to: ScreenPosition(row: lastRow, column: 0))
        return line()
    }

    /// The first or last line with text of the screen the window shows.
    public func moveInScreen(toEnd: Bool) -> String {
        let visible = engine.visibleRows
        move(to: ScreenPosition(row: toEnd ? min(visible.upperBound - 1, lastRow) : visible.lowerBound, column: 0))
        return line()
    }

    /// Everything from here to the end, for reading on.
    public func linesToEnd() -> [String] {
        engine.rows(position.row..<lastRow + 1).map { SpokenText(settings).line($0.trimmedText) }.filter { !$0.isEmpty }
    }

    // MARK: Words

    private func words(_ row: ScreenRow) -> [Range<Int>] {
        var result: [Range<Int>] = [], start: Int?
        for column in 0...row.cells.count {
            let isText = column < row.cells.count && (row.cells[column].isWideTail || !(row.cells[column].text.isEmpty || row.cells[column].text == " "))
            if isText, start == nil { start = column }
            if !isText, let from = start {
                result.append(from..<column)
                start = nil
            }
        }
        return result
    }

    private func currentWord() -> String {
        let row = row(position.row)
        guard let word = words(row).first(where: { $0.contains(position.column) }) else { return "" }
        return row.text(from: word.lowerBound, to: word.upperBound)
    }

    public func word(spelled: Bool = false) -> String {
        let text = currentWord(), spoken = SpokenText(settings)
        if text.isEmpty { return "blank" }
        return spelled ? spoken.spelled(text) : spoken.line(text).isEmpty ? spoken.spelled(text) : spoken.line(text)
    }

    public func moveWord(_ delta: Int) -> String {
        let here = position, inRow = words(row(here.row)), last = lastRow
        let next = delta < 0 ? inRow.last { $0.upperBound <= here.column || ($0.lowerBound < here.column && !$0.contains(here.column)) }
            : inRow.first { $0.lowerBound > here.column }
        if let next {
            move(to: ScreenPosition(row: here.row, column: next.lowerBound))
            return word()
        }
        var index = here.row + delta
        while index >= 0, index <= last {
            let found = words(row(index))
            if let target = delta < 0 ? found.last : found.first {
                move(to: ScreenPosition(row: index, column: target.lowerBound))
                return word()
            }
            index += delta
        }
        return (delta < 0 ? "Top, " : "Bottom, ") + word()
    }

    // MARK: Characters

    public func character(phonetic: Bool = false) -> String {
        let cells = row(position.row).cells
        let text = position.column < cells.count ? cells[position.column].text : ""
        let spoken = SpokenText(settings)
        return phonetic ? spoken.phonetic(text) : spoken.character(text.isEmpty ? " " : text)
    }

    public func moveCharacter(_ delta: Int) -> String {
        let here = position, cells = row(here.row).cells
        var column = here.column + delta
        while cells.indices.contains(column), cells[column].isWideTail { column += delta }
        let end = max(row(here.row).trimmedText.count, engine.cursor.row == here.row ? engine.cursor.column : 0)
        if column < 0 { return "Start, " + character() }
        if column > max(end, 0) || column >= cells.count { return "End, " + character() }
        move(to: ScreenPosition(row: here.row, column: column))
        return character()
    }

    public func moveToLineStart() -> String {
        move(to: ScreenPosition(row: position.row, column: row(position.row).cells.firstIndex { !$0.text.isEmpty && $0.text != " " } ?? 0))
        return character()
    }

    public func moveToLineEnd() -> String {
        let cells = row(position.row).cells
        var column = cells.lastIndex { !$0.text.isEmpty && $0.text != " " } ?? 0
        if column > 0, cells[column].isWideTail { column -= 1 }
        move(to: ScreenPosition(row: position.row, column: column))
        return character()
    }

    // MARK: Commands

    /// To the previous or next command line (the shell marks them); reads the command.
    public func moveCommand(_ delta: Int) -> String {
        var index = position.row + delta
        let last = lastRow
        while index >= 0, index <= last {
            let row = row(index)
            // Its first row: a command can go on in the next ones.
            if row.cells.contains(where: { $0.content == .prompt }), let start = row.cells.firstIndex(where: { $0.content == .input }) {
                move(to: ScreenPosition(row: index, column: start))
                let command = String(row.text(from: start)).trimmingCharacters(in: .whitespaces)
                return command.isEmpty ? "Empty command" : SpokenText(settings).line(command)
            }
            index += delta
        }
        return delta < 0 ? "No earlier command" : "No later command"
    }

    /// The output of the command the review cursor is in or right behind.
    public func outputOfCommand() -> [String] {
        var index = position.row
        func isCommand(_ i: Int) -> Bool { row(i).cells.contains { $0.content == .prompt } }
        if index > 0, isCommand(index), !row(index).cells.contains(where: { $0.content == .input }) || index == engine.cursor.row { index -= 1 }
        while index > 0, !isCommand(index) { index -= 1 }
        var lines: [String] = []
        index += 1
        let last = lastRow
        while index <= last, !isCommand(index) {
            let text = row(index).cells.filter { $0.content == .output && !$0.isWideTail }.map { $0.text.isEmpty ? " " : $0.text }.joined()
            lines.append(text.trimmingTrailingSpaces)
            index += 1
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    // MARK: Looks and places

    public func style() -> String {
        let cells = row(position.row).cells
        guard position.column < cells.count else { return StyleNames.describe(.plain) }
        var text = StyleNames.describe(cells[position.column].style)
        if let link = engine.link(at: position) { text += ", link to \(link)" }
        return text
    }

    public func place() -> String {
        let here = position, visible = engine.visibleRows
        let screenStart = max(0, engine.totalRows - visible.count)
        if here.row < screenStart { return "Column \(here.column + 1), \(screenStart - here.row) lines above the screen" }
        return "Column \(here.column + 1), line \(here.row - screenStart + 1) of \(visible.count)"
    }

    // MARK: Selecting

    public var isSelecting: Bool { anchor.flatMap(engine.position) != nil }

    public func startSelection() {
        if let anchor { engine.release(anchor) }
        anchor = engine.mark(position)
    }

    /// The text from where the selection started to here, both included; ends the selection.
    public func finishSelection() -> String? {
        guard let anchor, let start = engine.position(of: anchor) else { return nil }
        engine.release(anchor)
        self.anchor = nil
        let from = min(start, position), to = max(start, position)
        var text = ""
        for (offset, row) in engine.rows(from.row..<to.row + 1).enumerated() {
            let index = from.row + offset
            let part = row.text(from: index == from.row ? from.column : 0, to: index == to.row ? to.column + 1 : nil)
            text += row.wraps ? part : part.trimmingTrailingSpaces
            if index != to.row, !row.wraps { text += "\n" }
        }
        return text
    }
}
