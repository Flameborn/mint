import Foundation
import MintCore
import MintTerminal

/// Reads the screen and everything above it without moving the program's cursor. It stays with
/// its text while the terminal scrolls.
@MainActor
public final class ReviewCursor {
    let engine: TerminalEngine
    private var mark: TextMark?
    /// Where the program's cursor was when this one was moved. A mark, because rows count anew when
    /// the oldest lines of a full scrollback go.
    private var cursorMark: TextMark?
    /// Where a selection was started.
    private var anchor: TextMark?
    /// The column that moving by lines and pages keeps, so that a table can be read down a column.
    /// The start of the line until a move within a line chooses another.
    private var keptColumn = 0
    public var settings: MintSettings
    private var indentation = Indentation()

    public init(engine: TerminalEngine, settings: MintSettings = MintSettings()) {
        self.engine = engine
        self.settings = settings
    }

    public var position: ScreenPosition { mark.flatMap(engine.position) ?? engine.cursor }

    /// Moved by the user, no longer with the program's cursor.
    public var isPlaced: Bool { mark != nil }

    /// Back to the program's cursor, which the review cursor follows until it is moved again.
    public func reset() {
        for old in [mark, cursorMark] { if let old { engine.release(old) } }
        mark = nil
        cursorMark = nil
        keptColumn = 0
    }

    /// Whether the program's cursor moved since this one was.
    public var isLeftBehind: Bool { isPlaced && cursorMark.flatMap(engine.position) != engine.cursor }

    private func move(to position: ScreenPosition, keeping column: Int? = nil) {
        keptColumn = column ?? position.column
        let new = engine.mark(position), cursor = engine.mark(engine.cursor)
        for old in [mark, cursorMark] { if let old { engine.release(old) } }
        mark = new
        cursorMark = cursor
    }

    /// To a line, in the kept column. That may be behind its text: in a table the cell is empty then,
    /// and the last word of the line would belong to another column.
    private func move(toRow index: Int) {
        let cells = row(index).cells
        var column = min(keptColumn, max(0, cells.count - 1))
        if column > 0, cells[column].isWideTail { column -= 1 }
        move(to: ScreenPosition(row: index, column: column), keeping: keptColumn)
    }

    private func row(_ index: Int) -> ScreenRow { engine.rows(index..<index + 1).first ?? ScreenRow(cells: []) }
    private var lastRow: Int {
        // Rows below the cursor that nothing was written to are not there for the reader.
        let total = engine.totalRows, cursor = engine.cursor.row
        let below = engine.rows(cursor..<total)
        let text = cursor + (below.lastIndex { !$0.isBlank } ?? 0)
        return max(text, engine.images.compactMap { $0.rows?.last }.max() ?? 0)
    }

    // MARK: Reading. Each returns what to say.

    private func say(_ row: ScreenRow) -> String {
        let raw = row.trimmedText, text = SpokenText(settings).answer(raw)
        guard !text.isEmpty else { return "blank" }
        let change = settings.readsCode ? indentation.change(to: Indentation.of(raw)) : ""
        return change.isEmpty ? text : change + ", " + text
    }

    public func line() -> String {
        let index = position.row, row = row(index)
        guard let image = engine.image(row: index) else { return say(row) }
        let first = image.rows?.lowerBound ?? index
        // Text can stand beside a picture; there the picture is told once.
        if !row.isBlank { return index == first ? say(row) + ", " + title(image) : say(row) }
        return index == first ? title(image) : "image, line \(index - first + 1) of \(image.rows?.count ?? 1)"
    }

    private func title(_ image: TerminalImage) -> String { SpokenText(settings).line(image.title) }

    public func moveLine(_ delta: Int) -> String {
        let target = position.row + delta
        if target < 0 { return "Top, " + line() }
        if target > lastRow { return "Bottom, " + line() }
        move(toRow: target)
        return line()
    }

    /// A page is what the window shows, less one line to keep the thread.
    public func movePage(_ direction: Int) -> String {
        let page = max(1, engine.visibleRows.count - 1), last = lastRow, old = position.row
        let target = (old + direction * page).clamped(to: 0...last)
        move(toRow: target)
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
        let from = position.row
        let images = Dictionary(engine.images.compactMap { image in image.rows.map { (max($0.lowerBound, from), $0.upperBound > from ? title(image) : "") } }) { "\($0), \($1)" }
        return engine.rows(from..<lastRow + 1).enumerated().flatMap { offset, row in
            [row.isBlank ? "" : say(row), images[from + offset] ?? ""].filter { !$0.isEmpty && $0 != "blank" }
        }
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

    /// As they are on the screen, not as they are read.
    public var plainWord: String { currentWord() }
    public var plainLine: String { row(position.row).trimmedText.trimmingCharacters(in: .whitespaces) }

    public func word(spelled: Bool = false) -> String {
        let text = currentWord(), spoken = SpokenText(settings)
        if text.isEmpty { return "blank" }
        return spelled ? spoken.spelled(text) : spoken.line(text).isEmpty ? spoken.spelled(text) : spoken.line(text)
    }

    /// Within the line, as characters are.
    public func moveWord(_ delta: Int) -> String {
        let here = position, inRow = words(row(here.row))
        let next = delta < 0 ? inRow.last { $0.upperBound <= here.column || ($0.lowerBound < here.column && !$0.contains(here.column)) }
            : inRow.first { $0.lowerBound > here.column }
        guard let next else { return (delta < 0 ? "Start, " : "End, ") + word() }
        move(to: ScreenPosition(row: here.row, column: next.lowerBound))
        return word()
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
        let text = (cells.lastIndex { $0.isWideTail || !($0.text.isEmpty || $0.text == " ") } ?? -1) + 1
        let end = max(text, engine.cursor.row == here.row ? engine.cursor.column : 0)
        // From behind the text, where moving by lines can lead, back to its last character.
        var column = delta < 0 ? min(here.column, max(end, 1)) + delta : here.column + delta
        while cells.indices.contains(column), cells[column].isWideTail { column += delta }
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
                // The lines after it are read from their start, not from where the prompt ended.
                move(to: ScreenPosition(row: index, column: start), keeping: 0)
                let command = String(row.text(from: start)).trimmingCharacters(in: .whitespaces)
                return command.isEmpty ? "Empty command" : SpokenText(settings).line(command)
            }
            index += delta
        }
        return delta < 0 ? "No earlier command" : "No later command"
    }

    /// The output of the command the review cursor is in or right behind.
    public func outputOfCommand() -> [String] {
        var lines = engine.rows(outputRows).map { row in
            row.cells.filter { $0.content == .output && !$0.isWideTail }.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingTrailingSpaces
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// What the last command printed, or the running one so far, wherever the review cursor is; at most
    /// the last 5000 lines.
    public func outputOfLastCommand() -> [String] {
        var end = engine.cursor.row
        func isPrompt(_ row: ScreenRow) -> Bool { row.cells.contains { $0.content == .prompt } }
        func text(_ row: ScreenRow) -> String { row.cells.filter { $0.content == .output && !$0.isWideTail }.map { $0.text.isEmpty ? " " : $0.text }.joined().trimmingTrailingSpaces }
        if isPrompt(row(end)) {
            // Prompts may have several lines; one with a command in it is the last command's.
            while end > 0, isPrompt(row(end - 1)), !row(end - 1).cells.contains(where: { $0.content == .input && !$0.text.isEmpty }) { end -= 1 }
        } else {
            end += 1
        }
        var lines: [String] = [], start = end
        reading: while start > 0, end - start < 5000 {
            let from = max(0, start - 200)
            for row in engine.rows(from..<start).reversed() {
                if isPrompt(row) { break reading }
                lines.append(text(row))
            }
            start = from
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        return lines.reversed()
    }

    private var outputRows: Range<Int> {
        var index = position.row
        func isCommand(_ i: Int) -> Bool { row(i).cells.contains { $0.content == .prompt } }
        if index > 0, isCommand(index), !row(index).cells.contains(where: { $0.content == .input }) || index == engine.cursor.row { index -= 1 }
        while index > 0, !isCommand(index) { index -= 1 }
        let start = index + 1, last = lastRow
        var end = start
        while end <= last, !isCommand(end) { end += 1 }
        return min(start, end)..<end
    }

    /// "120 lines, 2 errors, 1 warning".
    public func outputSummary() -> String {
        let rows = engine.rows(outputRows)
        let severities = rows.compactMap(Severity.init)
        func part(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        let lines = outputOfCommand().count
        if lines == 0 { return "No output" }
        let errors = severities.count { $0 == .error }, warnings = severities.count { $0 == .warning }
        return [part(lines, "line"), errors > 0 ? part(errors, "error") : "", warnings > 0 ? part(warnings, "warning") : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// To the next line, up or down, that tells of an error or a warning.
    public func moveProblem(_ delta: Int) -> String {
        find(delta) { Severity($0) != nil } ?? (delta < 0 ? "No earlier problem" : "No later problem")
    }

    /// Lines that triggers marked, in the order they were printed.
    private var marks: [TextMark] = []

    public func addMark(row: Int) {
        guard let new = engine.mark(ScreenPosition(row: row, column: 0)) else { return }
        marks.append(new)
        if marks.count > 1000 { engine.release(marks.removeFirst()) }
    }

    /// To the next marked line, up or down.
    public func moveMark(_ delta: Int) -> String {
        let here = position.row, rows = marks.compactMap { engine.position(of: $0)?.row }
        guard let row = delta < 0 ? rows.filter({ $0 < here }).max() : rows.filter({ $0 > here }).min() else {
            return delta < 0 ? "No earlier mark" : "No later mark"
        }
        move(to: ScreenPosition(row: row, column: 0))
        return line()
    }

    /// Goes to the next line that `matches` and reads it; nil when there is none.
    private func find(_ delta: Int, _ matches: (ScreenRow) -> Bool) -> String? {
        let last = lastRow, chunk = 500
        var index = position.row + delta
        while index >= 0, index <= last {
            let range = delta < 0 ? max(0, index - chunk + 1)..<index + 1 : index..<min(last, index + chunk - 1) + 1
            let rows = engine.rows(range)
            if let hit = delta < 0 ? rows.lastIndex(where: matches) : rows.firstIndex(where: matches) {
                move(to: ScreenPosition(row: range.lowerBound + hit, column: 0))
                return line()
            }
            index = delta < 0 ? range.lowerBound - 1 : range.upperBound
        }
        return nil
    }

    // MARK: Searching

    /// The next line up or down that has `text`, with its number among all that do.
    public func search(_ text: String, _ delta: Int) -> String {
        let rows = engine.rows(0..<lastRow + 1).enumerated().filter { $0.element.text().localizedCaseInsensitiveContains(text) }.map(\.offset)
        guard !rows.isEmpty else { return "Not found" }
        let here = position.row
        guard let index = delta < 0 ? rows.lastIndex(where: { $0 < here }) : rows.firstIndex(where: { $0 > here }) else {
            return "No \(delta < 0 ? "earlier" : "later") match, \(rows.count) in all"
        }
        let found = row(rows[index])
        let column = found.text().range(of: text, options: .caseInsensitive).map { found.text().distance(from: found.text().startIndex, to: $0.lowerBound) }
        move(to: ScreenPosition(row: rows[index], column: found.column(ofCharacter: column ?? 0)))
        return "\(line()), \(index + 1) of \(rows.count)"
    }

    /// To the `count`th command line from the end (1 is the last one that was run).
    public func moveToCommand(fromEnd count: Int) -> String {
        var left = count, index = engine.cursor.row
        while index > 0 {
            index -= 1
            let cells = row(index).cells
            if cells.contains(where: { $0.content == .prompt }), cells.contains(where: { $0.content == .input && !$0.text.isEmpty }) { left -= 1 }
            if left == 0 {
                move(to: ScreenPosition(row: index, column: 0))
                return line()
            }
        }
        return "No longer in the scrollback"
    }

    public func move(toLink link: FoundLink) -> String {
        move(to: link.position)
        return line()
    }

    // MARK: Tables

    /// To the next cell of the table the review cursor is in: across says the column's title too,
    /// up and down stays in the column.
    public func moveCell(across: Int, down: Int) -> String {
        let here = position, last = lastRow
        func belongs(_ i: Int) -> Bool {
            let row = row(i)
            return !row.isBlank && !row.cells.contains { $0.content != .output }
        }
        guard belongs(here.row) else { return "No table" }
        var top = here.row, bottom = here.row
        while top > 0, here.row - top < 500, belongs(top - 1) { top -= 1 }
        while bottom < last, bottom - here.row < 500, belongs(bottom + 1) { bottom += 1 }
        let rows = engine.rows(top..<bottom + 1)
        guard let table = TextTable(rows) else { return "No table" }
        let column = table.column(at: here.column) + across, target = here.row + down
        // A title is one cell.
        if across != 0, here.row - top < table.titles { return across < 0 ? "Start" : "End" }
        if column < 0 { return "Start" }
        if column >= table.columns.count { return "End" }
        if target < top { return "Top" }
        if target > bottom { return "Bottom" }
        move(to: ScreenPosition(row: target, column: table.columns[column].lowerBound))
        let isTitle = target - top < table.titles
        let shown = isTitle ? rows[target - top].text().trimmingCharacters(in: .whitespaces) : table.cell(rows[target - top], column)
        let text = SpokenText(settings).answer(shown), cell = text.isEmpty ? "blank" : text
        if across != 0, let header = table.header, target - top > table.titles { return "\(header[column]), \(cell)" }
        return cell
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
