import MintCore
@testable import MintReader
import MintTerminal
import Testing

struct PronunciationTests {
    private func say(_ text: String, _ words: [Pronunciation], _ symbols: SymbolLevel = .some) -> String {
        var settings = MintSettings()
        settings.pronunciations = words
        settings.symbols = symbols
        return SpokenText(settings).line(text)
    }

    @Test func wordsAndSymbols() {
        let words = [Pronunciation("kubectl", "cube control"), Pronunciation("ls", "list"), Pronunciation("->", "to"), Pronunciation("-", "minus")]
        #expect(say("KUBECTL get", words) == "cube control get")
        // Not inside other words, and longer texts first.
        #expect(say("ls false", words) == "list false")
        #expect(say("a->b", words) == "a to b")
        #expect(say("tools", [Pronunciation("ls", "list", isWholeWord: false)]) == "too list")
        #expect(say("Git git", [Pronunciation("git", "jit", ignoresCase: false)]) == "Git jit")
    }

    @Test func whatWasPutInIsNotReplacedAgainAndEmptyIsSilent() {
        #expect(say("a b", [Pronunciation("a", "b"), Pronunciation("b", "a")]) == "b a")
        #expect(say("x noise y", [Pronunciation("noise", "")]) == "x y")
        #expect(say("same", [Pronunciation("", "never")]) == "same")
    }

    @Test func symbolsKeepTheirNameInTyping() {
        var settings = MintSettings()
        settings.pronunciations = [Pronunciation("~", "home"), Pronunciation("a", "never")]
        #expect(SpokenText(settings).character("~") == "home" && SpokenText(settings).character("a") == "a")
    }

    @MainActor @Test func marksStayWithTheirLines() {
        let e = TerminalEngine(columns: 20, rows: 4, scrollbackLines: 100, version: "t")
        for i in 0..<6 { e.process("line \(i)\r\n") }
        let r = ReviewCursor(engine: e)
        #expect(r.moveMark(-1) == "No earlier mark")
        r.addMark(row: 1)
        r.addMark(row: 3)
        for i in 6..<20 { e.process("line \(i)\r\n") }
        #expect(r.moveMark(-1) == "line 3")
        #expect(r.moveMark(-1) == "line 1")
        #expect(r.moveMark(-1) == "No earlier mark")
        #expect(r.moveMark(1) == "line 3")
    }

    @Test func emojiAndSignsOfTools() {
        var settings = MintSettings()
        #expect(SpokenText(settings).line("\u{2713} passes") == "check mark passes")
        #expect(SpokenText(settings).line("a \u{2192} b") == "a right arrow b")
        #expect(SpokenText(settings).line("\u{273B} Thinking") == "Thinking")
        #expect(SpokenText(settings).line("\u{1F680} go") == "\u{1F680} go")
        settings.emoji = .names
        #expect(SpokenText(settings).line("\u{1F680}\u{1F680}\u{1F680} go") == "3 rocket go")
        settings.emoji = .none
        #expect(SpokenText(settings).line("\u{1F680} go") == "go")
        // Asked for by itself it always has a name.
        #expect(SpokenText(settings).character("\u{1F680}") == "rocket")
    }

    @MainActor @Test func codeReadingTellsIndentationWhenItChanges() {
        let e = TerminalEngine(columns: 40, rows: 6, scrollbackLines: 100, version: "t")
        e.process("if x:\r\n    a.b()\r\n    c\r\n\r\nend")
        var settings = MintSettings()
        let r = ReviewCursor(engine: e, settings: settings)
        _ = r.moveToTop()
        #expect(r.moveLine(1) == "a.b()")
        settings.readsCode = true
        r.settings = settings
        #expect(r.moveToTop() == "if x colon")
        #expect(r.moveLine(1) == "indent 4, a dot b left paren right paren")
        #expect(r.moveLine(1) == "c")
        #expect(r.moveLine(1) == "blank")
        #expect(r.moveLine(1) == "no indent, end")
    }

    @MainActor @Test func firstLineAfterClearingTheScreenIsWhole() {
        let e = TerminalEngine(columns: 40, rows: 8, scrollbackLines: 100, version: "t")
        let r = ScreenReader(engine: e)
        e.process("$ clear; ./run")
        _ = r.update(at: 0)
        e.process("\r\n\u{1B}[H\u{1B}[2Jfirst line of output\r\nsecond\r\n")
        #expect(r.update(at: 5).map(\.text) == ["first line of output", "second"])
        // A line that goes on is still read from where it was left.
        e.process("one, ")
        _ = r.update(at: 10)
        e.process("two\r\n")
        #expect(r.update(at: 15).map(\.text) == ["two"])
    }
}
