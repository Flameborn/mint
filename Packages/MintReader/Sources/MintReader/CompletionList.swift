import Foundation
import MintCore

/// The completions a shell shows, read from the screen: Fish's pager and zsh's list below the
/// command line, bash's list above its new prompt.
public struct CompletionList: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var text: String
        public var description: String
        public var isSelected = false
    }

    /// Those on the screen, in the order Tab goes through them: down each column.
    public var items: [Item]
    /// How many come before the first and in all. Fish shows long lists in parts.
    public var firstIndex = 0
    public var total: Int
    /// With several columns shown in part, how long the last one is cannot be seen.
    public var totalIsExact = true
    /// Fish's history search (Ctrl+R), which has a field of its own for typing.
    public var isHistory = false

    public var selectedIndex: Int? { items.firstIndex(where: \.isSelected).map { firstIndex + $0 } }

    public init?(_ screen: ScreenSnapshot, _ line: InputLine) {
        guard line.isMarked, !screen.isAlternate else { return nil }
        func isList(_ row: Int) -> Bool {
            let cells = screen.rows[row].cells
            return !screen.rows[row].isBlank && !cells.contains { $0.content == .prompt } && cells.contains { $0.content == .input }
        }
        var range = line.rows.upperBound..<line.rows.upperBound
        while range.upperBound < screen.rows.count, isList(range.upperBound) { range = range.lowerBound..<range.upperBound + 1 }
        if range.isEmpty {
            range = line.rows.lowerBound..<line.rows.lowerBound
            while range.lowerBound > 0, isList(range.lowerBound - 1) { range = range.lowerBound - 1..<range.upperBound }
        }
        // While searching the history, the cursor is in the search field, the pager's first row.
        let cursorText = screen.rows[screen.cursorRow].trimmedText
        if cursorText.hasPrefix("search: ") || cursorText == "search:" {
            isHistory = true
            range = screen.cursorRow + 1..<screen.cursorRow + 1
            while range.upperBound < screen.rows.count, !screen.rows[range.upperBound].isBlank { range = range.lowerBound..<range.upperBound + 1 }
        }

        var rows: [[Item]] = [], firstRow = 0, allRows: Int?
        for index in range {
            let row = screen.rows[index], text = row.trimmedText
            if index == range.upperBound - 1 {
                if let m = text.wholeMatch(of: /\s*rows (\d+) to (\d+) of (\d+)\s*/) {
                    firstRow = (Int(m.1) ?? 1) - 1
                    allRows = Int(m.3)
                    continue
                }
                if let m = text.wholeMatch(of: /\s*\u{2026}?\s*and (\d+) more rows?\s*/) {
                    allRows = rows.count + (Int(m.1) ?? 0)
                    continue
                }
            }
            rows.append(isHistory ? [Item(text: text.trimmingCharacters(in: CharacterSet(charactersIn: " \u{25BA}")), description: "",
                                          isSelected: row.cells.contains { $0.style.isHighlighted })] : Self.items(row))
        }
        rows.removeAll(where: \.isEmpty)
        let columns = rows.map(\.count).max() ?? 0
        items = (0..<columns).flatMap { column in rows.compactMap { column < $0.count ? $0[column] : nil } }
        guard !items.isEmpty else { return nil }
        total = items.count
        if let allRows, allRows > rows.count {
            // Each column is `allRows` long; a part of one column is in order.
            total = allRows * columns
            totalIsExact = columns == 1
            firstIndex = firstRow
            if columns > 1, let row = rows.firstIndex(where: { $0.contains(where: \.isSelected) }),
               let column = rows[row].firstIndex(where: \.isSelected) {
                // Position the selected item right; the others follow in its column.
                let within = items.firstIndex(where: \.isSelected) ?? 0
                firstIndex = max(0, column * allRows + firstRow + row - within)
            }
        }
    }

    /// Items stand apart by two spaces or more; a description in brackets, or behind "--", belongs
    /// to the item before it.
    private static func items(_ row: ScreenRow) -> [Item] {
        var result: [Item] = [], column = 0
        let cells = row.cells
        func isGap(_ i: Int) -> Bool { i >= cells.count || (!cells[i].isWideTail && (cells[i].text.isEmpty || cells[i].text == " ")) }
        while column < cells.count {
            if isGap(column) { column += 1; continue }
            var end = column
            while end < cells.count, !(isGap(end) && isGap(end + 1)) { end += 1 }
            let text = row.text(from: column, to: end).trimmingCharacters(in: .whitespaces)
            let isSelected = cells[column].style.isHighlighted
            if text.hasPrefix("("), text.hasSuffix(")"), !result.isEmpty, result[result.count - 1].description.isEmpty {
                result[result.count - 1].description = String(text.dropFirst().dropLast())
            } else if text.hasPrefix("-- "), !result.isEmpty {
                result[result.count - 1].description = String(text.dropFirst(3))
            } else if text.hasSuffix(")"), let open = text.range(of: " (") {
                result.append(Item(text: String(text[..<open.lowerBound]), description: String(text[open.upperBound...].dropLast()), isSelected: isSelected))
            } else {
                result.append(Item(text: text, description: "", isSelected: isSelected))
            }
            column = end
        }
        return result
    }

    // MARK: Putting an item into the command

    /// The command with its last word replaced by `item`. zsh and bash list only the last part of
    /// a path.
    public static func command(_ typed: String, with item: String) -> String {
        let word = lastWord(typed)
        let before = typed.dropLast(word.count)
        if item.hasPrefix(word) || !word.contains("/") { return before + item }
        return before + word[...word.lastIndex(of: "/")!] + item
    }

    public static func lastWord(_ typed: String) -> String {
        var start = typed.startIndex, isEscaped = false
        for index in typed.indices {
            if typed[index] == " ", !isEscaped { start = typed.index(after: index) }
            isEscaped = typed[index] == "\\" && !isEscaped
        }
        return String(typed[start...])
    }

    /// An item of zsh or bash as it has to be typed. zsh marks kinds of files at the end
    /// (LIST_TYPES) and escapes names itself; bash does neither.
    public static func typed(_ item: String, isEscaped: Bool) -> String {
        if isEscaped { return item.last.map("@*%|=".contains) == true ? String(item.dropLast()) : item }
        return ShellQuoting.escape(item)
    }
}

/// Names of files as one word of a command.
public enum ShellQuoting {
    /// With backslashes, which every shell understands and which can still be completed.
    public static func escape(_ text: String) -> String {
        if text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            // A line end cannot be escaped with a backslash: quoted, it is only a character.
            return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        var result = ""
        for character in text {
            if character.isASCII, !character.isLetter, !character.isNumber, !"/._-+:@%,=".contains(character) { result += "\\" }
            result.append(character)
        }
        return result
    }
}
