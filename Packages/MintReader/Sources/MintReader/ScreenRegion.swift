import Foundation
import MintCore

/// A part of the screen, such as one pane of tmux or one window of vim.
public struct ScreenRegion: Equatable, Sendable {
    public var rows: Range<Int>
    public var columns: Range<Int>

    public init(rows: Range<Int>, columns: Range<Int>) {
        self.rows = rows
        self.columns = columns
    }

    public func contains(row: Int, column: Int) -> Bool { rows.contains(row) && columns.contains(column) }

    public func text(_ screen: ScreenSnapshot) -> [String] {
        rows.clamped(to: 0..<screen.rows.count).map {
            screen.rows[$0].text(from: columns.lowerBound, to: min(columns.upperBound, screen.rows[$0].cells.count)).trimmingCharacters(in: .whitespaces)
        }
    }

    private static let vertical: Set<Character> = ["|", "\u{2502}", "\u{2503}", "\u{2551}", "\u{2506}", "\u{2507}", "\u{250A}", "\u{250B}", "\u{254E}", "\u{254F}", "\u{258F}", "\u{2595}"]
    private static let horizontal: Set<Character> = ["-", "=", "\u{2500}", "\u{2501}", "\u{2550}", "\u{2504}", "\u{2505}", "\u{2508}", "\u{2509}", "\u{254C}", "\u{254D}"]

    /// The part between the lines drawn around a place, or the whole screen when there are none.
    public static func around(row: Int, column: Int, in screen: ScreenSnapshot) -> ScreenRegion {
        guard screen.rows.indices.contains(row), let width = screen.rows.map(\.cells.count).max() else { return ScreenRegion(rows: 0..<screen.rows.count, columns: 0..<0) }
        func character(_ r: Int, _ c: Int) -> Character? {
            screen.rows.indices.contains(r) && screen.rows[r].cells.indices.contains(c) ? screen.rows[r].cells[c].text.first : nil
        }
        func isVertical(_ r: Int, _ c: Int) -> Bool { character(r, c).map(vertical.contains) ?? false }
        /// A single bar in a text is no border: it has to go on above or below.
        func goesOn(_ r: Int, _ c: Int) -> Bool { isVertical(r, c) || (character(r, c).map { ("\u{250C}"..."\u{2570}").contains($0) } ?? false) }
        func isBorder(_ c: Int) -> Bool { isVertical(row, c) && (goesOn(row - 1, c) || goesOn(row + 1, c)) }
        let plain = screen.plainBackground
        var left = 0, right = width
        for c in stride(from: min(column, width - 1), through: 0, by: -1) where isBorder(c) && c != column { left = c + 1; break }
        for c in min(column + 1, width)..<max(width, column + 1) where isBorder(c) { right = c; break }

        /// A line across, a frame's edge, or a bar in another colour such as a status line.
        func divides(_ r: Int) -> Bool {
            if left > 0, !isVertical(r, left - 1) { return true }
            if right < width, !isVertical(r, right) { return true }
            let cells = (left..<right).filter { screen.rows[r].cells.indices.contains($0) }
            let lines = cells.count { character(r, $0).map { horizontal.contains($0) || ("\u{250C}"..."\u{254B}").contains($0) || ("\u{256D}"..."\u{2570}").contains($0) } ?? false }
            if lines * 10 >= cells.count * 6, cells.count > 3 { return true }
            return cells.count > 3 && cells.allSatisfy { screen.rows[r].cells[$0].style.isHighlighted(on: plain) }
        }
        var top = row, bottom = row + 1
        if !divides(row) {
            while top > 0, !divides(top - 1) { top -= 1 }
            while bottom < screen.rows.count, !divides(bottom) { bottom += 1 }
        }
        return ScreenRegion(rows: top..<bottom, columns: left..<right)
    }
}

extension ScreenSnapshot {
    /// In a full-screen program: the box the cursor is in, such as a field in a dialog, a dialog that
    /// only its background sets off, or the
    /// columns of its pane when a line from top to bottom splits the screen, as in tmux. The cells of
    /// a table in a text are neither: a box needs its upper corners, a pane the whole height.
    var partAtCursor: ScreenRegion? {
        guard isAlternate, cursorIsVisible else { return nil }
        let part = ScreenRegion.around(row: cursorRow, column: cursorColumn, in: self)
        let left = part.columns.lowerBound - 1, right = part.columns.upperBound
        let width = rows.map(\.cells.count).max() ?? 0
        if part.rows.lowerBound > 0, left >= 0 {
            let edge = rows[part.rows.lowerBound - 1].cells
            if ["\u{250C}", "\u{250F}", "\u{2554}", "\u{256D}"].contains(edge[safe: left]?.text),
               ["\u{2510}", "\u{2513}", "\u{2557}", "\u{256E}"].contains(edge[safe: right]?.text) { return part }
        }
        if let panel = panelAtCursor?.region, panel.columns.count < width { return panel }
        /// Up to two rows at the bottom are the program's own.
        func splits(_ column: Int) -> Bool {
            rows.count > 5 && rows.dropLast(2).allSatisfy { row in
                row.cells[safe: column]?.text.first.map { $0 == "|" || ("\u{2500}"..."\u{2570}").contains($0) } ?? false
            }
        }
        guard left >= 0 || right < width, left < 0 || splits(left), right >= width || splits(right) else { return nil }
        return ScreenRegion(rows: 0..<rows.count, columns: part.columns)
    }

    func limitedToPart() -> ScreenSnapshot { partAtCursor.map { limited(to: $0, without: []) } ?? self }

    /// The screen with nothing on it but `region`, or without the `silenced` parts.
    func limited(to region: ScreenRegion?, without silenced: [ScreenRegion]) -> ScreenSnapshot {
        guard region != nil || !silenced.isEmpty else { return self }
        var result = self
        for row in rows.indices {
            for column in rows[row].cells.indices
            where !(region?.contains(row: row, column: column) ?? true) || silenced.contains(where: { $0.contains(row: row, column: column) }) {
                result.rows[row].cells[column] = ScreenCell()
            }
        }
        return result
    }
}

/// A table that a program printed as text: columns are where every line has a gap. Lines above it
/// that do not keep to the columns, such as the month above the days of `cal`, are its titles.
public struct TextTable: Equatable, Sendable {
    public var columns: [Range<Int>]
    /// How many lines at the top are titles. Each is one cell, as wide as the table.
    public var titles = 0
    /// The names of the columns, when the first line below the titles has some.
    public var header: [String]?

    public init?(_ rows: [ScreenRow]) {
        guard rows.count > 1 else { return nil }
        var columns = Self.runs(rows)
        // The year, the months, and the command line in a shell that does not mark it. Fewer than
        // three lines below would have common gaps by chance.
        for count in 1...3 where rows.count - count >= 3 {
            let below = Self.runs(Array(rows.dropFirst(count)))
            if below.count > columns.count, rows.prefix(count).allSatisfy({ Self.isTitle($0, over: below) }) {
                columns = below
                titles = count
            }
        }
        guard columns.count > 1 else { return nil }
        self.columns = columns
        let names = columns.map { rows[titles].text(from: $0.lowerBound, to: $0.upperBound).trimmingCharacters(in: .whitespaces) }
        // Names are words; a first line with numbers is a line like the others.
        if names.allSatisfy({ !$0.isEmpty && !$0.contains(where: \.isNumber) }) { header = names }
    }

    /// The cells across that have text in any of the rows, without the gaps that all rows share.
    private static func runs(_ rows: [ScreenRow]) -> [Range<Int>] {
        let width = rows.map(\.cells.count).max() ?? 0
        var runs: [Range<Int>] = [], start: Int?
        for column in 0...width {
            let isText = column < width && rows.contains { row in
                guard row.cells.indices.contains(column) else { return false }
                let cell = row.cells[column]
                return cell.isWideTail || !(cell.text.isEmpty || cell.text == " ")
            }
            if isText, start == nil { start = column }
            if !isText, let from = start {
                runs.append(from..<column)
                start = nil
            }
        }
        return runs
    }

    /// Whether a line does not name the columns: at least half of its words stand over more than one,
    /// or at least half of the columns have no word. Names of columns may be wider than what is
    /// below them, and one of several words stands over what would be several columns.
    private static func isTitle(_ row: ScreenRow, over columns: [Range<Int>]) -> Bool {
        let words = runs([row])
        let wide = words.count { word in columns.count { $0.overlaps(word) } > 1 }
        let unnamed = columns.count { column in !words.contains { $0.overlaps(column) } }
        return !words.isEmpty && (wide * 2 >= words.count || unnamed * 2 >= columns.count)
    }

    public func cell(_ row: ScreenRow, _ column: Int) -> String {
        row.text(from: columns[column].lowerBound, to: min(columns[column].upperBound, row.cells.count)).trimmingCharacters(in: .whitespaces)
    }

    public func column(at position: Int) -> Int { columns.lastIndex { $0.lowerBound <= position } ?? 0 }
}
