import Foundation
import MintCore

/// Lists of command-line programs that show the chosen item with a symbol before it, or by leaving
/// all others faint: the questions of Claude Code, and of installers made with clack or Inquirer.
/// They hide the cursor or leave it elsewhere, add hints to the chosen item, and scroll.
enum ChoiceList {
    struct Item: Equatable {
        var row: Int
        /// Of the text, behind the symbols.
        var column: Int
        var text: String
        var hasPointer = false
        /// Of a box or round button; nil without one.
        var isOn: Bool?
        var isRound = false
        var isFaint = false

        /// The item with the state of its box in words. A round button needs none: the chosen one is on.
        var spoken: String { isOn.map { isRound ? text : "\(text), \(Self.name($0))" } ?? text }

        static func name(_ isOn: Bool) -> String { isOn ? "checked" : "not checked" }

        /// Whether it is the same item, with or without a hint behind it.
        func isSame(_ other: Item) -> Bool {
            column == other.column && (text == other.text || text.hasPrefix(other.text + " ") || other.text.hasPrefix(text + " "))
        }
    }

    private static let edges: Set<Character> = ["|", "\u{2502}", "\u{2503}", "\u{2551}"]
    private static let pointers: Set<Character> = [">", "\u{203A}", "\u{276F}", "\u{25B8}", "\u{25BA}", "\u{25B6}", "\u{2192}", "\u{279C}"]
    private static let boxes: [Character: Bool] = ["\u{25FB}": false, "\u{25FC}": true, "\u{2610}": false, "\u{2611}": true, "\u{2612}": true,
                                                   "\u{25EF}": false, "\u{25C9}": true]
    private static let buttons: [Character: Bool] = ["\u{25CB}": false, "\u{25CF}": true]

    private static func items(_ screen: ScreenSnapshot) -> [Item] {
        screen.rows.enumerated().compactMap { index, row in
            var item = Item(row: index, column: 0, text: "")
            for (column, cell) in row.cells.enumerated() {
                guard let character = cell.text.first, character != " " else { continue }
                if edges.contains(character) { continue }
                if item.isOn == nil, !item.hasPointer, pointers.contains(character) {
                    item.hasPointer = true
                } else if item.isOn == nil, let isOn = boxes[character] ?? buttons[character] {
                    item.isOn = isOn
                    item.isRound = buttons[character] != nil
                } else {
                    item.column = column
                    item.isFaint = cell.style.flags.contains(.faint)
                    item.text = row.text(from: column).trimmingCharacters(in: .whitespaces)
                    while let last = item.text.last, edges.contains(last) || last == " " { item.text.removeLast() }
                    return item.text.isEmpty ? nil : item
                }
            }
            return nil
        }
    }

    /// The one item with a box or button whose text is not faint.
    private static func unfaded(_ items: [Item]) -> Item? {
        let clear = items.filter { $0.isOn != nil && !$0.isFaint }
        guard clear.count == 1, let item = clear.first else { return nil }
        return items.contains { $0.isOn != nil && $0.isFaint && $0.column == item.column } ? item : nil
    }

    /// Several round buttons in one line, as in "(on) Yes / (off) No".
    private static func inLine(_ screen: ScreenSnapshot) -> Item? {
        for (index, row) in screen.rows.enumerated() {
            let found = row.cells.indices.filter { row.cells[$0].text.first.map { buttons[$0] != nil } ?? false }
            let on = found.filter { row.cells[$0].text == "\u{25CF}" }
            guard found.count > 1, on.count == 1, let start = on.first else { continue }
            let end = found.first { $0 > start } ?? row.cells.count
            var text = row.text(from: start + 1, to: end).trimmingCharacters(in: .whitespaces)
            if text.hasSuffix(" /") { text = String(text.dropLast(2)).trimmingTrailingSpaces }
            if !text.isEmpty { return Item(row: index, column: start, text: text, isOn: true, isRound: true) }
        }
        return nil
    }

    /// The chosen item, as far as one screen alone can tell. A pointer counts only at a hidden
    /// cursor and beside another item, because prompts begin with the same symbols.
    static func chosen(_ screen: ScreenSnapshot) -> Item? {
        let all = items(screen)
        if let item = inLine(screen) ?? unfaded(all) { return item }
        guard !screen.cursorIsVisible, let item = all.first(where: { $0.row == screen.cursorRow && $0.hasPointer }) else { return nil }
        return all.contains { abs($0.row - item.row) == 1 && !$0.hasPointer && $0.column == item.column } ? item : nil
    }

    /// The item a key moved to.
    static func movedTo(before: ScreenSnapshot, after: ScreenSnapshot) -> Item? {
        guard before.rows.count == after.rows.count else { return nil }
        if let new = inLine(after) { return inLine(before).flatMap { $0.row == new.row && $0.column != new.column ? new : nil } }
        let old = items(before), now = items(after)
        if let new = unfaded(now) { return unfaded(old).flatMap { $0.row == new.row && $0.isSame(new) ? nil : new } }
        // The item that had the pointer is still there without it, and another one has it.
        for new in now where new.hasPointer && !old.contains(where: { $0.hasPointer && $0.row == new.row && $0.isSame(new) }) {
            let left = old.contains { was in
                was.hasPointer && !was.isSame(new) && now.contains { !$0.hasPointer && $0.isSame(was) && abs($0.row - was.row) <= 3 }
            }
            if left { return new }
        }
        return nil
    }

    /// "checked" or "not checked", when a key changed the box of the chosen item.
    static func toggled(before: ScreenSnapshot, after: ScreenSnapshot) -> String? {
        guard before.rows.count == after.rows.count else { return nil }
        func current(_ all: [Item]) -> Item? { unfaded(all) ?? all.first { $0.hasPointer && $0.isOn != nil } }
        guard let old = current(items(before)), let new = current(items(after)), !new.isRound,
              old.row == new.row, old.isSame(new), let isOn = new.isOn, old.isOn != isOn else { return nil }
        return Item.name(isOn)
    }
}
