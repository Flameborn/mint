import Foundation
import MintCore
@testable import MintReader
import MintTerminal
import Testing

@MainActor
final class Reading {
    let engine: TerminalEngine
    let reader: ScreenReader
    var time = 100.0

    init(columns: Int = 60, rows: Int = 10, _ start: String = "", settings: MintSettings = MintSettings()) {
        engine = TerminalEngine(columns: columns, rows: rows, scrollbackLines: 5000, version: "test")
        engine.process(start)
        reader = ScreenReader(engine: engine, settings: settings)
    }

    /// Feeds output, as the answer to a key when there is one, and returns what is said.
    func after(_ key: KeyKind? = nil, _ output: String) -> [String] {
        time += 5
        if let key { reader.keyPressed(key, at: time) }
        engine.process(output)
        return reader.update(at: time + 0.05).map(\.text)
    }
}

/// A marked prompt, as Fish draws it.
let prompt = "\u{1b}]133;A\u{7}~> \u{1b}]133;B\u{7}"
private let grey = "\u{1b}[90m", normal = "\u{1b}[0m"

@MainActor
struct OutputTests {
    @Test func readsNewLinesOnceAndNotTheCommand() {
        let r = Reading(prompt)
        #expect(r.after(.character, "l") == ["l"])
        #expect(r.after(.enter, "\r\n\u{1b}]133;C\u{7}one\r\n\r\ntwo\r\n") == ["one", "two"])
        #expect(r.after(nil, "three\r\n\u{1b}]133;D;0\u{7}" + prompt) == ["three", "~>"])
        #expect(r.after(nil, "") == [])
    }

    @Test func promptThatComesLaterIsRead() {
        let r = Reading()
        #expect(r.after(nil, prompt) == ["~>"])
        #expect(r.after(.enter, "\r\n") == [])
        r.engine.process(prompt)
        #expect(r.reader.update(at: r.time + 0.1).map(\.text) == ["~>"])
        #expect(r.after(nil, "\r\nout\r\n") == ["out"])
        #expect(r.after(nil, prompt) == ["~>"])
        #expect(r.after(nil, "\r" + prompt) == [])
    }

    @Test func joinsWrappedLinesAndPartsOfLines() {
        let r = Reading(columns: 10)
        #expect(r.after(nil, "abcdefghijklmno\r\n") == ["abcdefghijklmno"])
        #expect(r.after(nil, "Name: ") == ["Name:"])
        #expect(r.after(nil, "x\r\n") == ["x"])
    }

    @Test func longOutputIsCutToItsEnd() {
        let r = Reading()
        let said = r.after(nil, (1...1000).map { "line \($0)\r\n" }.joined())
        #expect(said.first == "600 lines skipped")
        #expect(said.last == "line 1000")
    }

    @Test func outputOlderThanTheScrollbackDoesNotStopReading() {
        let engine = TerminalEngine(columns: 60, rows: 5, scrollbackLines: 0, version: "test")
        let reader = ScreenReader(engine: engine)
        engine.process((1...100).map { "line \($0)\r\n" }.joined())
        #expect(reader.update(at: 1).last?.text == "line 100")
    }

    @Test func progressLinesAreReadButNotAllTheTime() {
        let r = Reading()
        #expect(r.after(nil, "10 percent") == ["10 percent"])
        #expect(r.after(nil, "\r20 percent") == ["20 percent"])
        r.engine.process("\r30 percent")
        #expect(r.reader.update(at: r.time + 0.2).isEmpty)
    }

    @Test func spinnersAndBarsAreNoText() {
        let r = Reading(prompt + "npm i")
        func kinds(_ key: KeyKind?, _ output: String) -> [Spoken] {
            r.time += 5
            if let key { r.reader.keyPressed(key, at: r.time) }
            r.engine.process(output)
            return r.reader.update(at: r.time + 0.05)
        }
        #expect(kinds(.enter, "\r\n\u{1b}]133;C\u{7}") == [])
        #expect(kinds(nil, "\u{1b}[1G\u{1b}[0K\u{2819}") == [Spoken("", .working)])
        #expect(kinds(nil, "\u{1b}[1G\u{1b}[0K\u{2839}") == [Spoken("", .working)])
        // As npm prints its result over the spinner, and turns on.
        #expect(kinds(nil, "\u{1b}[1G\u{1b}[0Kadded 65 packages\r\n\u{2807}").map(\.text) == ["added 65 packages", ""])
        // The bar grows; its number is what counts, and at the end it is not read again as symbols.
        #expect(kinds(nil, "\r\u{1b}[K##    20.0%").map(\.percent) == [20])
        #expect(kinds(nil, "\r####  40.0%").map(\.percent) == [40])
        #expect(kinds(nil, "\r######100.0%\r\nend\r\n").map(\.text).last == "end")
    }

    @Test func quietWhenOutputIsOff() {
        var s = MintSettings()
        s.speaksOutput = false
        #expect(Reading(settings: s).after(nil, "text\r\n") == [])
    }
}

@MainActor
struct TypingTests {
    @Test func echoesDeletesAndMoves() {
        let r = Reading(prompt)
        #expect(r.after(.character, "a") == ["a"])
        #expect(r.after(.character, "B") == ["cap B"])
        #expect(r.after(.character, " ") == ["space"])
        #expect(r.after(.character, "-") == ["dash"])
        #expect(r.after(.left, "\u{8}") == ["dash"])
        #expect(r.after(.right, "\u{1b}[C") == ["end"])
        #expect(r.after(.backspace, "\u{8}\u{1b}[K") == ["dash"])
    }

    @Test func suggestionIsNotReadAsTyped() {
        let r = Reading(prompt)
        #expect(r.after(.character, "g\(grey)it status\(normal)\u{1b}[9D") == ["g"])
        #expect(r.reader.suggestedCommand == "git status")
        #expect(r.reader.typedText == "g")
        // Accepting it reads what was added.
        #expect(r.after(.right, "\u{1b}[5Git status") == ["it status"])
        #expect(r.reader.suggestedCommand == nil)
    }

    @Test func learnsUnusualSuggestionColours() {
        let r = Reading(prompt)
        #expect(r.after(.character, "g\u{1b}[35mit status\(normal)\u{1b}[9D") == ["g"])
        #expect(r.reader.suggestedCommand == "git status")
    }

    @Test func historyReadsTheWholeCommand() {
        let r = Reading(prompt)
        #expect(r.after(.up, "echo one") == ["echo one"])
        #expect(r.after(.up, "\u{1b}[4G\u{1b}[Kmake test") == ["make test"])
        #expect(r.after(.other, "\u{1b}[4G\u{1b}[K") == ["blank"])
    }

    /// Fish shows inverse, zsh in a colour, which part of the command was searched for.
    @Test func searchedHistoryReadsTheWholeCommand() {
        let r = Reading(columns: 30, prompt)
        _ = r.after(.character, "rea")
        let line = "\u{1b}[H\u{1b}[4G\u{1b}[J"
        #expect(r.after(.up, line + "\u{1b}[7mrea\(normal) doctor --json") == ["rea doctor --json"])
        #expect(r.after(.up, line + "cat \u{1b}[7mrea\(normal)dme.txt") == ["cat readme.txt"])
        #expect(r.after(.up, line + "\u{1b}[45mrea\(normal)d the whole of a line that wraps") == ["read the whole of a line that wraps"])
        #expect(r.after(.down, line + "cat \u{1b}[7mrea\(normal)dme.txt") == ["cat readme.txt"])
        #expect(r.after(.down, line + "rea") == ["rea"])
    }

    @Test func rightPromptIsNotTyped() {
        let r = Reading(prompt + "\u{1b}7\u{1b}[55Gst 1\u{1b}8")
        #expect(r.after(.character, "a") == ["a"])
        #expect(r.reader.typedText == "a")
        #expect(r.after(.character, " ") == ["space"])
        #expect(r.after(.left, "\u{8}") == ["space"])
        #expect(r.after(.right, "\u{1b}[C") == ["end"])
    }

    @Test func wordEcho() {
        var s = MintSettings()
        s.keyEcho = .words
        let r = Reading(prompt, settings: s)
        #expect(r.after(.character, "h") == [])
        #expect(r.after(.character, "i") == [])
        #expect(r.after(.character, " ") == ["hi"])
    }

    @Test func worksWithoutShellIntegration() {
        let r = Reading("$ ")
        #expect(r.after(.character, "l") == ["l"])
        #expect(r.after(.character, "s") == ["s"])
        #expect(r.after(.backspace, "\u{8} \u{8}") == ["s"])
        #expect(r.after(.enter, "\r\nfile\r\n$ ") == ["file", "$"])
    }
}

@MainActor
struct HighlightTests {
    @Test func completionPager() {
        let r = Reading(prompt + "git sta")
        #expect(r.after(.tab, "\r\nstash  status\u{1b}[A\u{1b}[11G") == ["stash  status"])
        #expect(r.after(.tab, "\r\n\u{1b}[7mstash\u{1b}[0m  status\u{1b}[A\u{1b}[11G") == ["stash"])
        #expect(r.after(.right, "\r\nstash  \u{1b}[7mstatus\u{1b}[0m\u{1b}[A\u{1b}[11G") == ["status"])
    }

    @Test func menuWithColouredBarAndStatusLine() {
        func menu(_ chosen: Int) -> String {
            "\u{1b}[H" + (0..<4).map { ($0 == chosen ? "\u{1b}[44m" : "") + "Item \($0)\u{1b}[0m\r\n" }.joined()
                + "\u{1b}[10;1H\u{1b}[7m" + "Row \(chosen)".padding(toLength: 60, withPad: " ", startingAt: 0) + "\u{1b}[0m\u{1b}[H"
        }
        let r = Reading("\u{1b}[?1049h" + menu(0))
        #expect(r.after(.down, menu(1)) == ["Item 1"])
        #expect(r.after(.down, menu(2)) == ["Item 2"])
        #expect(r.after(.up, menu(1)) == ["Item 1"])
    }

    @Test func menuThatOnlyChangesTextColourAndPointer() {
        func menu(_ chosen: Int) -> String {
            "\u{1b}[H" + ["Yes", "No", "Never"].enumerated().map { ($0.offset == chosen ? "\u{1b}[36m\u{276F} " : "  ") + $0.element + "\u{1b}[0m\u{1b}[K\r\n" }.joined()
        }
        let r = Reading("\u{1b}[?1049h" + menu(0))
        #expect(r.after(.down, menu(1)) == ["No"])
        #expect(r.after(.down, menu(2)) == ["Never"])
    }

    @Test func alternateScreenIsReadWhenItOpensAndQuietOnItsOwn() {
        let r = Reading("$ ")
        #expect(r.after(nil, "\u{1b}[?1049h\u{1b}[HHello\r\nWorld") == ["Hello", "World"])
        #expect(r.after(nil, "\u{1b}[5;1Hclock 12:00") == [])
        #expect(r.after(.up, "\u{1b}[H") == ["Hello"])
        #expect(r.after(nil, "\u{1b}[?1049l") == [])
    }

    @Test func whatAProgramPrintsAfterClosingIsRead() {
        let r = Reading(prompt + "fzf")
        #expect(r.after(.enter, "\r\n\u{1b}]133;C\u{7}\u{1b}[?1049h") == [])
        // The first thing drawn is the program opening, also when it comes later.
        #expect(r.after(nil, "\u{1b}[Happle\r\n~\r\n> ") == ["apple", ">"])
        #expect(r.after(.enter, "\u{1b}[?1049lapple\r\n\u{1b}]133;D;0\u{7}" + prompt) == ["apple", "~>"])
        #expect(r.after(nil, "") == [])
    }

    @Test func choiceOfAPickerBelowTheCommandIsRead() {
        let r = Reading(prompt + "fzf")
        _ = r.after(.enter, "\r\n\u{1b}]133;C\u{7}")
        _ = r.after(nil, "+----\r\n> \r\n  apple\u{1b}[A\u{1b}[3G")
        #expect(r.after(.enter, "\u{1b}[A\r\u{1b}[Japple\r\n" + prompt) == ["apple", "~>"])
    }

    @Test func statusLineAboveTheLastRowIsNoItem() {
        func status(_ text: String) -> String {
            "\u{1b}[9;1H\u{1b}[7m" + ("t.txt" + String(repeating: " ", count: 30) + text).padding(toLength: 60, withPad: " ", startingAt: 0) + "\u{1b}[0m"
        }
        let r = Reading("\u{1b}[?1049h\u{1b}[Hfirst\r\nsecond" + status("1,1") + "\u{1b}[H")
        #expect(r.after(.down, status("2,1") + "\u{1b}[2;1H") == ["second"])
        #expect(r.after(.right, status("2,2") + "\u{1b}[2;2H") == ["e"])
        // Scrolled under a cursor that stayed.
        #expect(r.after(.down, status("3,2") + "\u{1b}[2;1Hthird \u{1b}[2;2H") == ["third"])
    }

    @Test func themesWithTheirOwnBackgroundHighlightNothing() {
        func menu(_ chosen: Int) -> String {
            "\u{1b}[48;2;20;22;27m\u{1b}[H\u{1b}[2J" + (0..<4).map { ($0 == chosen ? "\u{1b}[44m" : "") + "Item \($0)\u{1b}[48;2;20;22;27m\r\n" }.joined() + "\u{1b}[H"
        }
        let r = Reading("\u{1b}[?1049h" + menu(0))
        #expect(HighlightTracker.runs(r.engine.snapshot()).map(\.text) == ["Item 0"])
        #expect(r.after(.down, menu(1)) == ["Item 1"])
        #expect(ScreenRegion.around(row: 6, column: 3, in: r.engine.snapshot()).rows.count > 1)
    }

    @Test func itemPickedByTypingStandsByItself() {
        func picked(_ text: String) -> String? { Reading("\u{1b}[?1049h\u{1b}[H" + text).reader.pickedItem }
        #expect(picked("  one\r\n\u{1b}[44m> two\u{1b}[0m\r\n> t") == "> two")
        #expect(picked("\u{2502} \u{1b}[44mtwo\u{1b}[0m \u{2502} preview\r\n> t") == "two")
        // A search match, a line under the cursor, and nothing.
        #expect(picked("the first \u{1b}[43mline\u{1b}[0m\r\n/line") == nil)
        #expect(picked("\u{1b}[44mtwo\u{1b}[0m") == nil)
        #expect(picked("one\r\n> x") == nil)
    }

    @Test func programsThatHideTheCursorAreReadByTheirHighlight() {
        func list(_ chosen: Int, _ hints: String) -> String {
            "\u{1b}[H\u{1b}[J" + (0..<3).map { "\u{2502}" + ($0 == chosen ? "\u{1b}[44m" : "") + "Item \($0)   \u{1b}[0m\u{2502}\r\n" }.joined() + "\u{1b}[10;1H" + hints
        }
        let r = Reading("\u{1b}[?1049h\u{1b}[?25l" + list(0, "keys: a"))
        #expect(r.after(.down, list(1, "keys: a")) == ["Item 1"])
        #expect(r.after(.character, list(2, "keys: a")) == ["Item 2"])
        // A dialog with a list, and back.
        #expect(r.after(.character, "\u{1b}[2;4H\u{1b}[42mCopy   \u{1b}[0m\u{1b}[10;1Hkeys: b") == ["Copy"])
        #expect(r.after(.other, list(2, "keys: a")) == ["Item 2"])
        // One without: what is new on the screen.
        #expect(r.after(.character, "\u{1b}[6;1HReally?\u{1b}[10;8H") == ["Really?"])
    }

    @Test func fieldInABoxIsReadWithoutWhatIsBesideIt() {
        let r = Reading("\u{1b}[?1049h\u{1b}[Habc\u{256D}\u{2500}\u{2500}\u{2500}\u{2500}\u{256E}x\r\n[3]\u{2502}    \u{2502}y\r\nabc\u{2570}\u{2500}\u{2500}\u{2500}\u{2500}\u{256F}z\u{1b}[2;5H")
        #expect(r.after(.character, "h") == ["h"])
        #expect(r.after(.character, "i") == ["i"])
        #expect(r.after(.backspace, "\u{1b}[D \u{1b}[D") == ["i"])
    }
}

@MainActor
struct ReviewTests {
    @Test func movesByLineWordAndCharacterIntoTheScrollback() {
        let e = TerminalEngine(columns: 40, rows: 4, scrollbackLines: 1000, version: "test")
        e.process((1...20).map { "line \($0) end\r\n" }.joined() + "$ ")
        let r = ReviewCursor(engine: e)
        #expect(r.line() == "dollar")
        #expect(r.moveLine(-1) == "line 20 end")
        #expect(r.moveWord(1) == "20")
        #expect(r.word(spelled: true) == "2, 0")
        #expect(r.moveWord(1) == "end")
        // Words stay in the line.
        #expect(r.moveWord(1) == "End, end")
        #expect(r.moveWord(-1) == "20" && r.moveWord(-1) == "line")
        #expect(r.moveWord(-1) == "Start, line")
        #expect(r.moveWord(1) == "20" && r.moveWord(1) == "end")
        #expect(r.moveCharacter(1) == "n")
        #expect(r.character(phonetic: true) == "november")
        #expect(r.moveToTop() == "line 1 end")
        #expect(r.moveLine(-1) == "Top, line 1 end")
        // New output does not move it off its text.
        e.process("more\r\n\r\n\r\n")
        #expect(r.line() == "line 1 end")
        #expect(r.movePage(1) == "line 4 end")
        #expect(r.moveToBottom().hasPrefix("blank"))
    }

    @Test func movesInTheScreen() {
        let e = TerminalEngine(columns: 40, rows: 5, scrollbackLines: 1000, version: "test")
        e.process((1...20).map { "\($0)\r\n" }.joined() + "$ ")
        let r = ReviewCursor(engine: e)
        #expect(r.moveInScreen(toEnd: false) == "17")
        e.scroll(.row(3))
        #expect(r.moveInScreen(toEnd: true) == "8")
        #expect(r.moveCharacter(-1) == "Start, 8")
    }

    @Test func commandsOutputAndCopying() {
        let e = TerminalEngine(columns: 40, rows: 10, scrollbackLines: 1000, version: "test")
        for (command, output) in [("echo a", "a"), ("ls", "x\r\n\r\ny")] {
            e.process(prompt + command + "\r\n\u{1b}]133;C\u{7}" + output + "\r\n\u{1b}]133;D;0\u{7}")
        }
        e.process(prompt)
        let r = ReviewCursor(engine: e)
        #expect(r.outputOfCommand() == ["x", "", "y"])
        #expect(r.moveCommand(-1) == "ls")
        #expect(r.outputOfCommand() == ["x", "", "y"])
        #expect(r.moveCommand(-1) == "echo a")
        #expect(r.moveCommand(-1) == "No earlier command")
        r.startSelection()
        _ = r.moveLine(1)
        #expect(r.finishSelection() == "echo a\na")
        #expect(r.finishSelection() == nil)
    }
}

struct SpokenTextTests {
    @Test func symbolsAndDecoration() {
        var s = MintSettings()
        #expect(SpokenText(s).line("a=b --flag, done.") == "a equals b dash dash flag, done.")
        #expect(SpokenText(s).line("==========") == "10 equals")
        #expect(SpokenText(s).line("\u{2502} text \u{2502}\u{E0B0}") == "text")
        s.symbols = .none
        #expect(SpokenText(s).line("a/b") == "a b")
        #expect(SpokenText(s).line("----------").isEmpty)
    }

    @Test func punctuationOffLeavesSymbolsOut() {
        var s = MintSettings()
        s.saysPunctuation = false
        s.readsCode = true
        let text = SpokenText(s)
        #expect(text.line("a > b | c=d ---- e") == "a b c d e")
        #expect(text.line("it's done, see file.txt (new)") == "it's done, see file.txt (new)")
        #expect(text.line("\u{276F} ls") == "ls")
        #expect(text.line("\u{2713} passes") == "check mark passes")
        #expect(text.line("->").isEmpty && text.line("...").isEmpty)
        // Asked for with a key, a line of symbols is not told as blank.
        #expect(text.answer("->") == "dash greater" && text.answer("a > b") == "a b" && text.answer("").isEmpty)
        #expect(text.character(">") == "greater")
    }

    @Test func colours() {
        #expect(StyleNames.describe(.plain) == "plain text")
        #expect(StyleNames.describe(ScreenStyle(text: .palette(1), background: .rgb(0, 0, 130), flags: .bold)) == "bold, red on dark blue")
        #expect(StyleNames.name(.palette(196)) == "red")
        #expect(StyleNames.name(.palette(240)) == "dark grey")
    }
}
