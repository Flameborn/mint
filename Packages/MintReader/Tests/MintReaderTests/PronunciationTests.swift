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
}
