import Foundation
import MintCore
import MintTerminal

/// Something to say.
public struct Spoken: Equatable, Sendable {
    public enum Kind: Sendable {
        /// The answer to a key: a typed character, the line or item moved to.
        case reply
        /// Text a program printed.
        case output
        case prompt
        /// A progress bar, or a line that is redrawn with another percentage.
        case progress
        /// A spinner turns; the text is what stands beside it, or empty.
        case working
        /// Mint's own words, such as an exit status.
        case message
    }

    public var text: String
    public var kind: Kind
    /// The first colour in the line, when it has one.
    public var color: ScreenColor?
    /// Where a line that was printed starts, unless a full-screen program drew it.
    public var row: Int?
    /// Of progress: how far it is, and the words before it, which tell bars apart.
    public var percent = 0
    public var bar = ""
    /// Spaces before the text on the screen.
    public var indent = 0

    public init(_ text: String, _ kind: Kind, color: ScreenColor? = nil, row: Int? = nil, indent: Int = 0) {
        self.row = row
        self.indent = indent
        self.text = text
        self.kind = kind
        self.color = color
    }
}

/// Which key went to the program, as far as it matters for what to read.
public enum KeyKind: Sendable {
    case character, backspace, forwardDelete, left, right, wordLeft, wordRight, up, down, home, end, tab, enter, other
}

/// Decides what to say when the screen changed: what was typed, where the cursor went, which item
/// got the highlight, or what a program printed. It compares the screen with the one it saw last,
/// so it reads the result of a key and never the key itself.
///
/// Call `keyPressed` for every key sent to the program, and `update` whenever the screen has been
/// quiet for a moment.
@MainActor
public final class ScreenReader {
    /// How long after a key a change still counts as its result.
    static let replyTime = 1.0
    /// More new lines than this at once are cut to the last ones.
    public var mostLines = 400

    private let engine: TerminalEngine
    public var settings: MintSettings
    /// The screen as it was read last.
    public private(set) var screen: ScreenSnapshot
    private var firstRow: Int
    public private(set) var line: InputLine
    /// Everything before it has been read or was there before.
    private var readMark: TextMark?
    private var key: (kind: KeyKind, time: TimeInterval)?
    private var suggestionStyles: Set<ScreenStyle> = []
    private var lastLineReading: TimeInterval = 0
    /// Where reading stopped when a full-screen program opened. It goes on there when it closes.
    private var markBeforeProgram: TextMark?
    /// A full-screen program opened, but has not drawn anything yet.
    private var isOpening = false
    /// After Return in a full-screen program, until the next key: what is printed there is read, as
    /// from a shell in tmux.
    private var readsPrinted = false
    /// The line at the cursor grew since it was read.
    private var hasUnreadLine = false
    /// Chosen items that were read, for programs that hide the cursor.
    private var chosenItems: [String] = []

    /// In full-screen programs: only this part is read, and also when it changes by itself.
    public private(set) var region: ScreenRegion?
    /// Parts that are never read, such as a clock.
    public private(set) var silenced: [ScreenRegion] = []

    public func follow(_ region: ScreenRegion?) {
        self.region = region
        startOver()
    }

    public func silence(_ regions: [ScreenRegion]) {
        silenced = regions
        startOver()
    }

    /// Takes the screen as it is now, without reading it.
    private func startOver() {
        screen = snapshot()
        line = InputLine(screen.limitedToPart(), suggestionStyles: suggestionStyles)
    }

    /// A moment of a terminal, taken on whichever thread its output comes in.
    public struct Moment: Sendable {
        let screen: ScreenSnapshot
        let cursor: ScreenPosition
        let mark: TextMark?

        public init(_ engine: TerminalEngine) {
            screen = engine.snapshot()
            cursor = engine.cursor
            mark = engine.mark(cursor)
        }
    }

    /// Everything there was at that moment was there before Mint: nothing of it is read, but all that came since.
    public func takeAsRead(_ moment: Moment) {
        screen = moment.screen
        line = InputLine(screen.limitedToPart(), suggestionStyles: suggestionStyles)
        firstRow = moment.cursor.row - screen.cursorRow
        if let readMark { engine.release(readMark) }
        readMark = moment.mark
    }

    private func snapshot() -> ScreenSnapshot {
        let now = engine.snapshot()
        return now.isAlternate ? now.limited(to: region, without: silenced) : now
    }

    public init(engine: TerminalEngine, settings: MintSettings = MintSettings()) {
        self.engine = engine
        self.settings = settings
        screen = engine.snapshot()
        firstRow = engine.cursor.row - screen.cursorRow
        line = InputLine(screen.limitedToPart())
        readMark = engine.mark(engine.cursor)
    }

    public func keyPressed(_ kind: KeyKind, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        readsPrinted = kind == .enter
        hasUnreadLine = false
        key = (kind, time)
    }

    /// The command as it would be with the shell's suggestion accepted; nil without one.
    public var suggestedCommand: String? {
        line.suggestion.isEmpty ? nil : line.text + line.suggestion
    }

    /// In a program where typing narrows down a list: the item that Return would take.
    public var pickedItem: String? {
        line.isMarked || !screen.cursorIsVisible ? nil : HighlightTracker.picked(screen)
    }

    /// What is typed so far.
    public var typedText: String { line.text.trimmingTrailingSpaces }

    public func update(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [Spoken] {
        let now = snapshot()
        let cursor = engine.cursor
        let nowFirst = cursor.row - now.cursorRow
        var nowLine = InputLine(now.limitedToPart(), suggestionStyles: suggestionStyles)
        let reply = key.flatMap { time - $0.time <= Self.replyTime ? $0.kind : nil }
        learnSuggestionStyle(now, &nowLine, reply)
        guard now != screen || nowFirst != firstRow else { return [] }

        let before = screen, beforeLine = line, beforeFirst = firstRow
        var mark = readMark.flatMap(engine.position)
        if let old = mark, isRewritten(before, upTo: old) { mark = ScreenPosition(row: old.row, column: 0) }
        defer {
            screen = now
            firstRow = nowFirst
            line = nowLine
            if let readMark { engine.release(readMark) }
            readMark = engine.mark(cursor)
        }

        var result: [Spoken]
        if now.isAlternate != before.isAlternate {
            if now.isAlternate {
                // A full-screen program opened: read its screen.
                if let markBeforeProgram { engine.release(markBeforeProgram) }
                markBeforeProgram = readMark
                readMark = nil
                isOpening = now.rows.allSatisfy(\.isBlank)
                chosenItems = []
                result = settings.speaksOutput ? lines(now.rows, inProgram: true) : []
            } else {
                // One closed: the old screen is back. What was printed since then is new, such as
                // the choice made in fzf.
                region = nil
                silenced = []
                let start = markBeforeProgram.flatMap(engine.position)
                if let markBeforeProgram { engine.release(markBeforeProgram) }
                markBeforeProgram = nil
                result = start.map { $0 < cursor ? newText(from: $0, to: cursor) : [] } ?? []
            }
        } else if now.isAlternate, isOpening {
            isOpening = now.rows.allSatisfy(\.isBlank)
            result = settings.speaksOutput ? lines(now.rows, inProgram: true) : []
        } else if now.isAlternate {
            let dialog = region != nil || reply == nil || reply == .character || reply == .backspace ? [] : openedDialog(before, now)
            let printed = dialog.isEmpty && readsPrinted && region == nil && settings.speaksOutput ? printedLines(before, now) : []
            result = !dialog.isEmpty ? dialog : !printed.isEmpty ? printed
                : reply.map { answer($0, before, now, beforeLine, nowLine, sameLine: before.cursorRow == now.cursorRow) } ?? []
            if result.isEmpty, region != nil, settings.speaksOutput {
                // Lines that only moved, because the part scrolled, are not new.
                var old = Dictionary(before.rows.map { ($0.trimmedText.trimmingCharacters(in: .whitespaces), 1) }, uniquingKeysWith: +)
                result = lines(now.rows, inProgram: true).filter { line in
                    guard let count = old[line.text], count > 0 else { return true }
                    old[line.text] = count - 1
                    return false
                }
            }
        } else {
            result = readMain(before, now, beforeLine, nowLine, beforeFirst, nowFirst, cursor, mark, reply, time)
            result += newChoice(before, now, nowLine, beforeFirst, nowFirst, reply, said: result)
        }
        result.removeAll { $0.text.isEmpty && $0.kind != .working }
        // The first thing said answers the key; what follows arrives on its own.
        if !result.isEmpty { key = nil }
        return result
    }

    /// Whether a program cleared the screen and printed something else where the text read last stood.
    /// Prompts are left out: shells redraw them, often in a shorter form.
    private func isRewritten(_ before: ScreenSnapshot, upTo mark: ScreenPosition) -> Bool {
        guard mark.column > 0, let old = before.rows[safe: before.cursorRow]?.cells, let new = engine.rows(mark.row..<mark.row + 1).first?.cells else { return false }
        func text(_ cell: ScreenCell?) -> String { cell.map { $0.text.isEmpty ? " " : $0.text } ?? " " }
        return (0..<mark.column).contains { new[safe: $0]?.content == .output && text(old[safe: $0]) != text(new[safe: $0]) }
    }

    private func readMain(_ before: ScreenSnapshot, _ now: ScreenSnapshot, _ beforeLine: InputLine, _ nowLine: InputLine,
                          _ beforeFirst: Int, _ nowFirst: Int, _ cursor: ScreenPosition, _ mark: ScreenPosition?,
                          _ reply: KeyKind?, _ time: TimeInterval) -> [Spoken] {
        let sameLine = beforeFirst + beforeLine.rows.lowerBound == nowFirst + nowLine.rows.lowerBound
        // A picker below the command removed itself, and what it printed stands in its place, before
        // the mark.
        if reply == .enter, nowLine.isMarked, !beforeLine.isMarked, !before.rows[before.cursorRow].isBlank,
           engine.rows(beforeFirst + before.cursorRow..<beforeFirst + before.cursorRow + 1).first?.trimmedText != before.rows[before.cursorRow].trimmedText {
            return changedRows(before, now, beforeFirst, nowFirst, onlyAbove: true)
                + newText(from: ScreenPosition(row: cursor.row, column: 0), to: cursor)
        }
        // A program that hid the cursor removed its list, and wrote its last words or its next question
        // further up. A shell's prompt may stand there already.
        if reply == nil || reply == .enter || reply == .other, !before.cursorIsVisible, !beforeLine.isMarked, let mark,
           cursor < mark || (now.cursorIsVisible && mark.row >= nowFirst && isRedrawn(before, now, beforeFirst, nowFirst, above: mark.row)),
           now.rows[(now.cursorRow + 1)...].allSatisfy(\.isBlank) {
            let old = before.rows.map(\.trimmedText)
            let fresh = changedRows(before, now, beforeFirst, nowFirst, onlyAbove: true).filter { line in
                // What was on the screen before is only drawn again.
                let words = line.text.trimmingCharacters(in: .alphanumerics.inverted)
                return !words.isEmpty && !old.contains { $0.contains(words) }
            } + newText(from: ScreenPosition(row: cursor.row, column: 0), to: cursor)
            if !fresh.isEmpty { return fresh }
        }
        // Before what is new up to the cursor: some programs move it with the chosen item, past
        // items that were never read as output.
        if let reply, !nowLine.isMarked, beforeFirst == nowFirst, let said = listAnswer(reply, before, now) { return said }
        if sameLine {
            // A spinner or a bar, also when it is the first a command shows.
            if reply == nil || reply == .enter, !nowLine.isMarked, nowLine.text != beforeLine.text, settings.speaksOutput,
               let meter = meter(nowLine.text, nowLine.characters.starts(with: beforeLine.characters) ? .shown : .redrawn) { return [meter] }
            // A prompt behind output that was read already, or what a command prints right away.
            if reply == .enter || (nowLine.isMarked && !beforeLine.isMarked), let mark, mark < cursor {
                return newText(from: mark, to: cursor)
            }
            if let reply { return answer(reply, before, now, beforeLine, nowLine, sameLine: true) }
            // A shell redraws its command line by itself (suggestions, colours).
            if nowLine.isMarked { return [] }
            if let mark, mark < cursor, beforeLine.characters.count <= nowLine.characters.count,
               nowLine.characters.starts(with: beforeLine.characters) {
                return newText(from: mark, to: cursor)
            }
            // Progress on one line: not more often than it can be followed.
            if nowLine.text != beforeLine.text, settings.speaksOutput, time - lastLineReading >= 2 {
                lastLineReading = time
                return [Spoken(nowLine.text.trimmingTrailingSpaces, .output)]
            }
            return changedRows(before, now, beforeFirst, nowFirst, onlyAbove: true)
        }
        if let mark, mark < cursor {
            let fresh = newText(from: mark, to: cursor)
            if !fresh.isEmpty { return fresh }
        } else if mark == nil {
            // What was read last is older than the scrollback keeps.
            return newText(from: ScreenPosition(row: max(0, cursor.row - mostLines - 1), column: 0), to: cursor)
        }
        // The cursor went to another line of what is being typed or shown.
        if let reply {
            if reply == .enter, nowLine.text.allSatisfy({ $0 == " " }) { return [] }
            if nowLine.isMarked, nowLine.text == beforeLine.text, reply != .up, reply != .down { return [] }
            return answer(reply, before, now, beforeLine, nowLine, sameLine: false)
        }
        return nowLine.isMarked ? [] : changedRows(before, now, beforeFirst, nowFirst, onlyAbove: false)
    }

    /// Whether text above a row of the terminal is no longer what it was.
    private func isRedrawn(_ before: ScreenSnapshot, _ now: ScreenSnapshot, _ beforeFirst: Int, _ nowFirst: Int, above end: Int) -> Bool {
        before.rows.enumerated().contains { index, row in
            guard index + beforeFirst < end, !row.isBlank, let new = now.rows[safe: index + beforeFirst - nowFirst] else { return false }
            return new.trimmedText != row.trimmedText
        }
    }

    /// A question with a list appeared: its items below the cursor, and which one is chosen, since
    /// only a symbol or a colour shows it.
    private func newChoice(_ before: ScreenSnapshot, _ now: ScreenSnapshot, _ nowLine: InputLine, _ beforeFirst: Int, _ nowFirst: Int,
                           _ reply: KeyKind?, said: [Spoken]) -> [Spoken] {
        guard settings.speaksOutput, settings.tracksHighlight, !nowLine.isMarked, let choice = ChoiceList.chosen(now) else { return [] }
        let old = ChoiceList.chosen(before)
        guard old == nil || (reply == .enter && old != choice) else { return [] }
        var result: [Spoken] = []
        if choice.hasPointer {
            let known = Dictionary(uniqueKeysWithValues: before.rows.enumerated().map { ($0.offset + beforeFirst, $0.element.trimmedText) })
            result = lines(now.rows.indices.filter { $0 >= now.cursorRow && known[$0 + nowFirst] != now.rows[$0].trimmedText }.map { now.rows[$0] })
                .filter { line in !said.contains { $0.text == line.text } }
        }
        return result + [Spoken("Selected: \(choice.spoken)", .message)]
    }

    /// A key opened a dialog with a field and a list, or another in its place: what stands above the
    /// field, the field, and the chosen item, which only a colour shows.
    private func openedDialog(_ before: ScreenSnapshot, _ now: ScreenSnapshot) -> [Spoken] {
        guard settings.speaksOutput, settings.tracksHighlight, let panel = now.panelAtCursor?.region,
              panel.columns.count < now.rows[now.cursorRow].cells.count, let item = HighlightTracker.picked(now) else { return [] }
        func title(_ screen: ScreenSnapshot, _ region: ScreenRegion) -> String? { region.text(screen).first { !$0.isEmpty } }
        // The same dialog can be higher or lower when its list gets shorter.
        if let old = before.panelAtCursor?.region, title(before, old) == title(now, panel) { return [] }
        let shown = now.limited(to: panel, without: [])
        return lines(Array(shown.rows[panel.rows.lowerBound...now.cursorRow]), inProgram: true) + [Spoken("Selected: \(item)", .message)]
    }

    // MARK: Output

    /// A spinner or a bar; nil for a line that is read as it is.
    private func meter(_ text: String, _ state: LineMeter.State) -> Spoken? {
        switch LineMeter.read(text, state) {
        case .text: return nil
        case .working(let rest): return Spoken(rest, .working)
        case .progress(let percent, let bar, let rest):
            var result = Spoken(rest, .progress)
            result.percent = percent
            result.bar = bar
            return result
        }
    }

    /// What programs printed between two places, and the shell's prompt, line by line. Typed
    /// commands are left out: they were read while typing.
    private func newText(from start: ScreenPosition, to end: ScreenPosition) -> [Spoken] {
        guard settings.speaksOutput else { return [] }
        var first = start.row, result: [Spoken] = []
        if end.row - first > mostLines {
            let skipped = end.row - first - mostLines
            first = end.row - mostLines
            result.append(Spoken("\(skipped) lines skipped", .output))
        }
        var output = "", prompt = "", color: ScreenColor?, lineStart: Int?, wholeLine = ""
        for (offset, row) in engine.rows(first..<end.row + 1).enumerated() {
            let index = first + offset
            if lineStart == nil { lineStart = index }
            let from = index == start.row ? start.column : 0, to = index == end.row ? end.column : row.cells.count
            // Of a line that was read in part, the rest may be the end of a bar.
            wholeLine += row.text(to: to)
            for column in from..<max(from, min(to, row.cells.count)) {
                let cell = row.cells[column]
                if cell.isWideTail { continue }
                let text = cell.text.isEmpty ? " " : cell.text
                switch cell.content {
                case .output:
                    output += text
                    if color == nil, text != " ", cell.style.text != .standard { color = cell.style.text }
                case .prompt: prompt += text
                case .input: break
                }
            }
            if !row.wraps || index == end.row {
                let isDone = index < end.row
                if prompt.isEmpty, !output.allSatisfy({ $0 == " " }) {
                    if var meter = meter(wholeLine, isDone ? .done : .shown) {
                        meter.row = lineStart
                        result.append(meter)
                        output = ""
                    } else if case .text(let text) = LineMeter.read(output, isDone ? .done : .shown) { output = String(repeating: " ", count: Indentation.of(output)) + text }
                }
                wholeLine = ""
                for (text, kind) in [(output, Spoken.Kind.output), (prompt, .prompt)] {
                    let trimmed = text.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty { result.append(Spoken(trimmed, kind, color: kind == .output ? color : nil, row: lineStart, indent: Indentation.of(text))) }
                }
                output = ""
                prompt = ""
                color = nil
                lineStart = nil
            }
        }
        return result
    }

    /// What a full-screen program printed at the cursor, line by line like a terminal, also when its
    /// part of the screen scrolled. Empty when it did something else, such as only move the cursor.
    private func printedLines(_ before: ScreenSnapshot, _ now: ScreenSnapshot) -> [Spoken] {
        guard before.cursorIsVisible, now.cursorIsVisible, before.rows.count == now.rows.count else { return [] }
        let part = now.partAtCursor
        let shown = part.map { now.limited(to: $0, without: []) } ?? now
        let old = (part.map { before.limited(to: $0, without: []) } ?? before).rows.map(\.trimmedText), new = shown.rows.map(\.trimmedText)
        let line = before.cursorRow, end = now.cursorRow
        // How far it scrolled: what stood above the cursor is still there, further up.
        let scrolled = (0...line).first { by in by < max(line, 1) && old[by..<line].elementsEqual(new[0..<line - by]) }
        var start: Int
        if let scrolled {
            start = line - scrolled
            guard end >= start else { return [] }
            if new[start] == old[line] {
                // The line was read or typed before, unless it grew since then.
                if !hasUnreadLine { start += 1 }
                hasUnreadLine = false
            } else if end == start, !old[line].isEmpty {
                // A line that is still being written, or a progress bar: read once it is done.
                hasUnreadLine = true
                return lines([shown.rows[start]], .redrawn).filter { $0.kind != .output }
            }
        } else {
            // More than a screen of it: what is left. Elsewhere the program drew something new.
            guard end >= line, end >= now.rows.count - 3, line > 0 else { return [] }
            start = 0
            hasUnreadLine = false
        }
        guard start <= end, scrolled != 0 || (start...end).contains(where: { new[$0] != old[$0] }) else { return [] }
        return lines(Array(shown.rows[start..<end]), inProgram: true) + lines([shown.rows[end]], .shown, inProgram: true)
    }

    private func changedRows(_ before: ScreenSnapshot, _ now: ScreenSnapshot, _ beforeFirst: Int, _ nowFirst: Int, onlyAbove: Bool) -> [Spoken] {
        guard settings.speaksOutput else { return [] }
        let old = Dictionary(uniqueKeysWithValues: before.rows.enumerated().map { ($0.offset + beforeFirst, $0.element.trimmedText) })
        return lines(now.rows.enumerated().filter { index, row in
            (!onlyAbove || index < now.cursorRow) && !row.isBlank && old[index + nowFirst] != row.trimmedText
        }.map(\.element), .redrawn)
    }

    /// `inProgram`: vim, Neovim and less put a tilde in each row after the end of the file.
    /// With a `state`, spinners and bars are told apart; the rows of a page are read as they are.
    private func lines(_ rows: [ScreenRow], _ state: LineMeter.State? = nil, inProgram: Bool = false) -> [Spoken] {
        rows.filter { !inProgram || $0.trimmedText != "~" }.map { row in
            let text = row.text().trimmingCharacters(in: .whitespaces)
            if let state, let meter = meter(text, state) { return meter }
            return Spoken(text, .output, color: row.cells.first { $0.style.text != .standard && !$0.text.isEmpty && $0.text != " " }?.style.text,
                          indent: Indentation.of(row.text()))
        }.filter { !$0.text.isEmpty || $0.kind == .working }
    }

    // MARK: Answers to keys

    /// The item a key moved to or checked in a list that marks it with a symbol; nil elsewhere.
    private func listAnswer(_ key: KeyKind, _ before: ScreenSnapshot, _ now: ScreenSnapshot) -> [Spoken]? {
        guard settings.tracksHighlight, key != .enter else { return nil }
        if let state = ChoiceList.toggled(before: before, after: now) { return [Spoken(state, .reply)] }
        // Letters move too in some lists, but only where nothing is typed.
        guard !now.cursorIsVisible || (key != .character && key != .backspace) else { return nil }
        return ChoiceList.movedTo(before: before, after: now).map { [Spoken($0.spoken, .reply)] }
    }

    private func answer(_ key: KeyKind, _ before: ScreenSnapshot, _ now: ScreenSnapshot,
                        _ old: InputLine, _ new: InputLine, sameLine: Bool) -> [Spoken] {
        // Where a program hides the cursor, letters are commands, and only the highlight shows
        // where the user is.
        let hidesCursor = now.isAlternate && !now.cursorIsVisible
        func say(_ item: String) -> [Spoken] {
            chosenItems = chosenItems.suffix(20).filter { $0 != item } + [item]
            return [Spoken(item, .reply)]
        }
        // A command line is no list: what is highlighted in it is what the history was searched for,
        // or a selection. Completions stand below it.
        let listStart = new.isMarked ? new.rows.upperBound : 0
        if settings.tracksHighlight, hidesCursor || (key != .character && key != .backspace),
           let item = HighlightTracker.movedTo(before: before, after: now, from: listStart) {
            return say(item)
        }
        if !new.isMarked, let said = listAnswer(key, before, now) { return said }
        // Moved within its row, a hidden cursor still follows what is typed.
        if hidesCursor, before.cursorRow != now.cursorRow || before.cursorColumn == now.cursorColumn {
            if settings.tracksHighlight, let item = HighlightTracker.chosen(before: before, after: now, known: chosenItems) { return say(item) }
            return lines(now.rows.indices.filter { !now.rows[$0].isBlank && now.rows[$0].trimmedText != before.rows[safe: $0]?.trimmedText }.map { now.rows[$0] }, inProgram: true)
        }
        if sameLine {
            if let edit = readEdit(key, old, new) { return edit }
            // A completion list opened below, or a program drew something elsewhere.
            if key == .character || key == .backspace, new.isMarked { return [] }
            let changed = now.rows.indices.filter { !new.rows.contains($0) && !now.rows[$0].isBlank && now.rows[$0].trimmedText != before.rows[safe: $0]?.trimmedText }
            return lines(changed.map { now.rows[$0] })
        }
        // Moved to another line: the line, or in full-screen programs that drew a new page, the page.
        let changed = now.rows.indices.filter { !now.rows[$0].isBlank && now.rows[$0].trimmedText != before.rows[safe: $0]?.trimmedText }
        if !new.isMarked, changed.count > now.rows.count / 2, key != .up, key != .down { return lines(changed.map { now.rows[$0] }, inProgram: now.isAlternate) }
        let text = new.text.trimmingCharacters(in: .whitespaces)
        return [Spoken(text.isEmpty ? "blank" : text, .reply, indent: Indentation.of(new.text))]
    }

    /// What typing or moving did to the line; nil when neither the text nor the cursor changed.
    private func readEdit(_ key: KeyKind, _ old: InputLine, _ new: InputLine) -> [Spoken]? {
        let spoken = SpokenText(settings)
        func say(_ text: String) -> [Spoken] { [Spoken(text, .reply)] }
        func sayPart(_ part: [String]) -> [Spoken] {
            part.count == 1 ? say(spoken.character(part[0])) : say(part.joined().trimmingCharacters(in: .whitespaces))
        }
        if old.characters == new.characters {
            guard old.cursor != new.cursor else { return nil }
            if key == .wordLeft || key == .wordRight { return say(new.wordAtCursor.isEmpty ? "end" : new.wordAtCursor) }
            return say(new.characterAtCursor.map(spoken.character) ?? "end")
        }
        let limit = min(old.characters.count, new.characters.count)
        var prefix = 0, suffix = 0
        while prefix < limit, old.characters[prefix] == new.characters[prefix] { prefix += 1 }
        while suffix < limit - prefix, old.characters[old.characters.count - 1 - suffix] == new.characters[new.characters.count - 1 - suffix] { suffix += 1 }
        let removed = Array(old.characters[prefix..<old.characters.count - suffix])
        let added = Array(new.characters[prefix..<new.characters.count - suffix])

        if new.characters.allSatisfy({ $0 == " " }), old.characters.count > 1 { return say("blank") }
        if key == .up || key == .down { return say(new.text.trimmingCharacters(in: .whitespaces)) }
        if removed.isEmpty {
            guard key == .character, added.count == 1 else { return sayPart(added) }
            var result: [Spoken] = []
            if settings.keyEcho.speaksWords, !(added[0].first?.isLetter ?? false), !(added[0].first?.isNumber ?? false), !new.wordBeforeCursor.isEmpty {
                result += say(new.wordBeforeCursor)
            }
            if settings.keyEcho.speaksCharacters { result += say(spoken.character(added[0])) }
            return result
        }
        if added.isEmpty { return sayPart(removed) }
        // Replaced: another command from the history, or a completion that rewrote a word.
        return say(new.text.trimmingCharacters(in: .whitespaces))
    }

    /// Text that shows up behind the cursor right after typing at the end of the line is a
    /// suggestion, whatever colour the user's theme gives it.
    private func learnSuggestionStyle(_ now: ScreenSnapshot, _ nowLine: inout InputLine, _ reply: KeyKind?) {
        guard reply == .character, nowLine.isMarked, nowLine.suggestion.isEmpty, line.isMarked, line.suggestion.isEmpty,
              line.cursor == line.characters.count, nowLine.cursor == line.cursor + 1, nowLine.characters.count > nowLine.cursor,
              let row = now.rows[safe: now.cursorRow], let style = row.cells[safe: now.cursorColumn]?.style else { return }
        suggestionStyles.insert(style)
        nowLine = InputLine(now, suggestionStyles: suggestionStyles)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
