import Foundation
import MintCore
import MintReader
import MintTerminal
import Testing

struct MeaningTests {
    @Test func percentages() {
        #expect(Percentage.find("Downloading 45.3% of 10 MB") == 45)
        #expect(Percentage.find("100 %|###|") == 100)
        #expect(Percentage.find("250%") == nil)
        #expect(Percentage.find("a 5 b") == nil)
        var steps = ProgressSteps()
        #expect([0, 5, 9, 10, 14, 31, 100].map { steps.step($0) } == [nil, nil, nil, 10, nil, 31, 100])
        #expect(steps.step(55, bar: "other") == 55)
    }

    @Test func triggers() {
        var t = Trigger()
        t.pattern = #"(\w+) failed"#
        t.isRegex = true
        t.speaks = "Look: $1, $0. $x"
        var red = Trigger()
        red.pattern = "a.b"
        red.color = "red"
        red.program = "make"
        var broken = Trigger()
        broken.pattern = "("
        broken.isRegex = true
        let set = TriggerSet([t, red, broken])
        #expect(set.hits(Spoken("Build FAILED", .output), program: "x").map(\.spoken) == ["Look: Build, Build FAILED. $x"])
        #expect(set.hits(Spoken("a.b", .output, color: .palette(9)), program: "make").count == 1)
        #expect(set.hits(Spoken("a.b", .output), program: "make").isEmpty)
        #expect(set.hits(Spoken("axb", .output, color: .palette(1)), program: "make").isEmpty)
        #expect(set.hits(Spoken("a.b", .output, color: .palette(1)), program: "vim").isEmpty)
    }

    @Test func links() {
        let e = TerminalEngine(columns: 40, rows: 12, scrollbackLines: 100, version: "t")
        e.process("See https://example.com/a_(b), or (http://x.org/).\r\n")
        e.process("\u{1b}]8;;https://real.example\u{1b}\\https://bank.example\u{1b}]8;;\u{1b}\\ here\r\n")
        e.process("src/main.c:12:5: error, nothing/there.c and README.md\r\n")
        e.process("https://example.com/a/very/long/address/that/wraps\r\n")
        let links = LinkFinder.links(in: e, rows: 0..<e.totalRows, folder: "/p") { ["/p/src/main.c", "/p/README.md"].contains($0) }
        #expect(links.map(\.title) == ["https://example.com/a_(b)", "http://x.org/", "https://bank.example, https://real.example",
                                       "src/main.c:12:5", "README.md", "https://example.com/a/very/long/address/that/wraps"])
        #expect(links[3].target == .file(path: "/p/src/main.c", line: 12))
        #expect(links[4].position == ScreenPosition(row: links[3].position.row + 1, column: 4))
    }

    @MainActor @Test func searchProblemsAndSummary() {
        let e = TerminalEngine(columns: 40, rows: 6, scrollbackLines: 1000, version: "t")
        e.process(prompt + "make\r\n\u{1b}]133;C\u{7}ok\r\nx.c: error: bad\r\n0 errors here\r\n\u{1b}[33mcareful\u{1b}[0m\r\nMore ok\r\n\u{1b}]133;D;1\u{7}" + prompt)
        let r = ReviewCursor(engine: e)
        #expect(r.outputSummary() == "5 lines, 1 error, 1 warning")
        #expect(r.moveProblem(-1) == "careful")
        #expect(r.moveProblem(-1) == "x.c: error: bad")
        #expect(r.moveProblem(-1) == "No earlier problem")
        r.reset()
        #expect(r.search("OK", -1) == "More ok, 2 of 2")
        #expect(r.character() == "o")
        #expect(r.search("ok", -1) == "ok, 1 of 2")
        #expect(r.search("ok", -1) == "No earlier match, 2 in all")
        #expect(r.search("zzz", 1) == "Not found")
        #expect(r.moveToCommand(fromEnd: 1).hasSuffix("make"))
    }

    @Test func rulesOfPrograms() {
        var s = MintSettings(), rule = ProgramRule()
        rule.program = "vim"
        rule.keyEcho = KeyEcho.none
        s.programRules = [rule]
        #expect(s.effective(for: "vim").keyEcho == .none)
        #expect(s.effective(for: "less") == s)
        #expect(s.feedback(.suggestion).sound == "Tink")
        s.feedback["suggestion"] = Feedback()
        #expect(s.feedback(.suggestion).sound == "")
    }
}
