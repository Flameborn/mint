import Foundation
import MintCore
import MintReader
import MintTerminal
import Testing

struct CompletionListTests {
    private func list(_ command: String, _ rows: String, above: Bool = false) -> CompletionList? {
        let engine = TerminalEngine(columns: 80, rows: 12, scrollbackLines: 10, version: "test")
        let prompt = "\u{1b}]133;A\u{7}> \u{1b}]133;B\u{7}"
        engine.process(prompt + command)
        if above { engine.process("\r\n" + rows + "\r\n" + prompt + command) } else { engine.process("\u{1b}7\r\n" + rows + "\u{1b}8") }
        let screen = engine.snapshot()
        return CompletionList(screen, InputLine(screen))
    }

    @Test func fishWithDescriptionsAndSelection() throws {
        let l = try #require(list("git sta", "stash  (Stash away changes)  \u{1b}[7mstatus  (Show the status)\u{1b}[0m"))
        #expect(l.items.map(\.text) == ["stash", "status"])
        #expect(l.items.map(\.description) == ["Stash away changes", "Show the status"])
        #expect(l.selectedIndex == 1 && l.total == 2)
    }

    @Test func columnsAreReadDownwards() throws {
        let l = try #require(list("ls /usr/", "/usr/bin/  /usr/libexec/  /usr/sbin/\r\n/usr/lib/  /usr/local/"))
        #expect(l.items.map(\.text) == ["/usr/bin/", "/usr/lib/", "/usr/libexec/", "/usr/local/", "/usr/sbin/"])
    }

    @Test func longListsAreCounted() throws {
        let first = try #require(list("git ", "add   (Add files)\r\nam    (Apply)\r\n\u{2026}and 72 more rows"))
        #expect(first.total == 74 && first.firstIndex == 0 && first.items.count == 2)
        let last = try #require(list("git ", "verify-tag  (Check)\r\n\u{1b}[7mwrite-tree\u{1b}[0m  (Create)\r\nrows 78 to 79 of 79"))
        #expect(last.selectedIndex == 78 && last.total == 79 && last.totalIsExact)
    }

    @Test func bashAboveThePromptAndNothingElsewhere() throws {
        let l = try #require(list("cat a", "a1   a 2", above: true))
        #expect(l.items.map(\.text) == ["a1", "a 2"])
        #expect(list("cat a", "") == nil)
    }

    @Test func itemsGoIntoTheCommand() {
        #expect(CompletionList.command("git sta", with: "status") == "git status")
        #expect(CompletionList.command("ls /usr/l", with: "lib/") == "ls /usr/lib/")
        #expect(CompletionList.command("cat a\\ b", with: "a\\ bc") == "cat a\\ bc")
        #expect(CompletionList.typed("X11@", isEscaped: true) == "X11")
        #expect(CompletionList.typed("a 'b'", isEscaped: false) == "a\\ \\'b\\'")
        #expect(ShellQuoting.escape("a\nb") == "'a\nb'")
    }
}
