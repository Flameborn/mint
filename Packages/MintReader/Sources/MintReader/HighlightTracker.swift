import Foundation
import MintCore

/// Finds the item a menu, list or completion pager moved its highlight to, by comparing colours
/// before and after a key. This is what makes programs readable that move a coloured bar and
/// leave the cursor where it is.
public enum HighlightTracker {
    struct Run: Equatable {
        var row: Int
        var columns: Range<Int>
        var text: String
        var isInPanel = false

        /// The item with its mark in words: opencode puts a small square before the one in use.
        var spoken: String {
            let mark = "\u{25AA} "
            return isInPanel && text.hasPrefix(mark) ? text.dropFirst(mark.count).trimmingCharacters(in: .whitespaces) + ", current" : text
        }
    }

    /// `start`: the first row that can hold an item. Rows above it are left out.
    public static func movedTo(before: ScreenSnapshot, after: ScreenSnapshot, from start: Int = 0) -> String? {
        guard before.rows.count == after.rows.count else { return nil }
        return byBackground(before, after, from: start) ?? byTextStyle(before, after, from: start)
    }

    // MARK: Inverse or coloured background

    /// Which cells are highlighted: on the screen's background, or on that of the panel they are in.
    private struct Lights {
        let screen: ScreenSnapshot
        let plain: ScreenColor
        let panels: [Panel]

        init(_ screen: ScreenSnapshot) {
            self.screen = screen
            plain = screen.plainBackground
            panels = Panel.all(in: screen, plain: plain)
        }

        func panel(_ row: Int, _ column: Int) -> Panel? { panels.isEmpty ? nil : Panel.around(row: row, column: column, in: panels) }

        func isLit(_ row: Int, _ column: Int) -> Bool {
            guard let style = screen.rows[safe: row]?.cells[safe: column]?.style, style.isHighlighted(on: plain) else { return false }
            return panel(row, column)?.ground != Panel.Ground(style)
        }

        /// The panel the cursor is in: while a dialog is open, what is behind it is no item.
        var current: Panel? { screen.cursorIsVisible ? panel(screen.cursorRow, screen.cursorColumn) : nil }

        var runs: [Run] {
            var result: [Run] = []
            for (index, row) in screen.rows.enumerated() {
                var start: Int?, place: Panel?
                func end(_ column: Int) {
                    guard let from = start else { return }
                    let text = row.text(from: from, to: column).trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty { result.append(Run(row: index, columns: from..<column, text: text, isInPanel: place != nil)) }
                    start = nil
                }
                for column in row.cells.indices {
                    guard isLit(index, column) else { end(column); continue }
                    let here = panel(index, column)
                    // What stands beside a panel is not part of its item.
                    if start != nil, here != place { end(column) }
                    if start == nil { (start, place) = (column, here) }
                }
                end(row.cells.count)
            }
            guard let current else { return result }
            return result.filter { current.region.contains(row: $0.row, column: $0.columns.lowerBound) }
        }
    }

    static func runs(_ screen: ScreenSnapshot) -> [Run] { Lights(screen).runs }

    private static func byBackground(_ before: ScreenSnapshot, _ after: ScreenSnapshot, from start: Int) -> String? {
        let lights = Lights(before)
        let old = lights.runs
        let new = runs(after).filter { $0.row >= start && !old.contains($0) && !isStatusLine($0, before, after) }
        guard !new.isEmpty else { return nil }
        // Best: the text was there already and only now got its highlight.
        let lit = new.filter { run in
            let was = before.rows[run.row]
            return !run.columns.contains { lights.isLit(run.row, $0) }
                && was.text(from: run.columns.lowerBound, to: run.columns.upperBound).trimmingCharacters(in: .whitespaces) == run.text
        }
        if !lit.isEmpty { return joined(lit) }
        // The list scrolled under a highlight that stayed in place, or appeared with one. Bars over
        // the whole width at the bottom or top are status lines.
        let items = new.filter { run in
            let isBar = run.columns.count >= after.rows[run.row].cells.count - 1
            return !(isBar && (run.row == after.rows.count - 1 || run.row == 0))
        }
        return items.count == 1 ? items[0].spoken : nil
    }

    /// A bar over the whole width that stayed in its row while the cursor went elsewhere, or that
    /// still starts with the same word before a wide gap: Neovim's file name and position.
    private static func isStatusLine(_ run: Run, _ before: ScreenSnapshot, _ after: ScreenSnapshot) -> Bool {
        guard after.cursorIsVisible, run.row != after.cursorRow, run.columns.count >= after.rows[run.row].cells.count - 1,
              let old = runs(before).first(where: { $0.row == run.row }), old.columns == run.columns else { return false }
        if (before.cursorRow, before.cursorColumn) != (after.cursorRow, after.cursorColumn) { return true }
        return run.text.contains("    ") && old.text.prefix { $0 != " " } == run.text.prefix { $0 != " " }
    }

    /// The chosen item of a list that is narrowed down by typing somewhere else, as in fzf. It
    /// stands by itself, unlike a search match or a selection in a text, which has text beside it.
    static func picked(_ screen: ScreenSnapshot) -> String? {
        let edges: Set<String> = ["", " ", "|", "\u{2502}", "\u{2503}", "\u{2551}", "\u{2590}"]
        let lights = Lights(screen)
        return lights.runs.filter { run in
            let cells = screen.rows[run.row].cells
            let panel = lights.panel(run.row, run.columns.lowerBound)?.region.columns
            let beside = [run.columns.lowerBound - 2, run.columns.lowerBound - 1, run.columns.upperBound, run.columns.upperBound + 1]
                .filter { panel?.contains($0) ?? true }
            let isBar = run.columns.count >= cells.count - 1 && (run.row == 0 || run.row == screen.rows.count - 1 || run.text.contains("    "))
            return run.row != screen.cursorRow && !isBar && beside.allSatisfy { edges.contains(cells[safe: $0]?.text ?? "") }
        }.min { $0.columns.lowerBound < $1.columns.lowerBound }?.spoken
    }

    /// For programs that hide the cursor: the chosen item when a key changed more than one, as when
    /// a dialog closes. `known` are items read before, the last one at the end.
    static func chosen(before: ScreenSnapshot, after: ScreenSnapshot, known: [String]) -> String? {
        guard before.rows.count == after.rows.count else { return nil }
        let old = runs(before), now = runs(after)
        let new = now.filter { run in
            let isBar = run.columns.count >= after.rows[run.row].cells.count - 1 && (run.row == 0 || run.row == after.rows.count - 1)
            // Partly covered by a dialog is not newly chosen.
            return !isBar && !old.contains { $0 == run || ($0.row == run.row && $0.columns.count > run.columns.count && $0.text.contains(run.text)) }
        }
        // A dialog closed beside the item that was chosen all along.
        if new.isEmpty, old.contains(where: { !now.contains($0) }) { return known.last { item in now.contains { $0.spoken == item } } }
        return known.last { item in new.contains { $0.spoken == item } } ?? new.first?.spoken
    }

    /// An item over several rows is read whole; of separate ones, the first.
    private static func joined(_ runs: [Run]) -> String {
        var text = runs[0].spoken, last = runs[0]
        for run in runs.dropFirst() {
            guard run.row == last.row || (run.row == last.row + 1 && run.columns.lowerBound == runs[0].columns.lowerBound) else { break }
            text += " " + run.spoken
            last = run
        }
        return text
    }

    // MARK: Only the text's colour or weight

    private static let pointers: Set<Character> = [">", "*", "-", "+", "\u{203A}", "\u{276F}", "\u{25B8}", "\u{25BA}", "\u{25B6}", "\u{25CF}",
                                                   "\u{25CB}", "\u{25C9}", "\u{25C6}", "\u{2022}", "\u{2192}", "\u{279C}", "\u{25C7}", "\u{2502}"]

    private struct Look {
        var text: String
        var style: ScreenStyle
        var hasPointer: Bool
    }

    private static func look(_ row: ScreenRow) -> Look? {
        var hasPointer = false
        for (index, cell) in row.cells.enumerated() {
            guard let character = cell.text.first, character != " " else { continue }
            if pointers.contains(character) {
                if character != "\u{2502}" { hasPointer = true }
                continue
            }
            let text = row.text(from: index).trimmingCharacters(in: .whitespaces)
            return Look(text: text, style: cell.style, hasPointer: hasPointer)
        }
        return nil
    }

    private static func byTextStyle(_ before: ScreenSnapshot, _ after: ScreenSnapshot, from start: Int) -> String? {
        let old = before.rows.map(look), new = after.rows.map(look)
        /// Rows whose text stayed and whose look changed: one lost the highlight, one got it.
        let changed = new.indices.filter { i in
            guard i >= start, let a = old[i], let b = new[i], a.text == b.text else { return false }
            return a.style != b.style || a.hasPointer != b.hasPointer
        }
        guard changed.count == 2, let x = new[changed[0]], let y = new[changed[1]] else { return nil }
        guard let oldX = old[changed[0]], let oldY = old[changed[1]], x.style == oldY.style, y.style == oldX.style else { return nil }
        if x.hasPointer != y.hasPointer { return x.hasPointer ? x.text : y.text }
        // The look fewer lines have is the highlight.
        let xs = new.count { $0?.style == x.style }, ys = new.count { $0?.style == y.style }
        if xs != ys { return xs < ys ? x.text : y.text }
        if x.style.flags.contains(.bold) != y.style.flags.contains(.bold) { return x.style.flags.contains(.bold) ? x.text : y.text }
        return nil
    }
}
