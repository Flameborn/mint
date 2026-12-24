import Foundation
import MintCore
@testable import MintTerminal
import Testing

struct EngineTests {
    private func engine(_ columns: Int = 20, _ rows: Int = 5, scrollback: Int = 1000) -> TerminalEngine {
        TerminalEngine(columns: columns, rows: rows, scrollbackLines: scrollback, version: "Mint test")
    }

    @Test func textColoursAndCursor() {
        let e = engine()
        e.process("a\u{1b}[1;31mred\u{1b}[0m \u{1b}[7msel\u{1b}[0m \u{1b}[48;2;1;2;3mx")
        let s = e.snapshot()
        #expect(s.rows[0].trimmedText == "ared sel x")
        #expect(s.rows[0].cells[1].style == ScreenStyle(text: .palette(1), flags: .bold))
        #expect(s.rows[0].cells[5].style.isHighlighted)
        #expect(s.rows[0].cells[9].style.background == .rgb(1, 2, 3))
        #expect(s.cursorColumn == 10)
        #expect(!s.isAlternate)
    }

    @Test func wideAndCombinedCharacters() {
        let e = engine()
        e.process("\u{65E5}e\u{301}\u{1F469}\u{200D}\u{1F4BB}!")
        #expect(e.snapshot().rows[0].trimmedText.hasPrefix("\u{65E5}e\u{301}"))
        #expect(e.snapshot().rows[0].cells[1].isWideTail)
    }

    @Test func marksFollowTextIntoTheScrollback() throws {
        let e = engine()
        e.process("first\r\n")
        let mark = try #require(e.mark(ScreenPosition(row: 0, column: 0)))
        for i in 0..<50 { e.process("line \(i)\r\n") }
        let position = try #require(e.position(of: mark))
        #expect(e.rows(position.row..<position.row + 1)[0].trimmedText == "first")
        #expect(e.cursor.row == 51)
        #expect(e.totalRows == 52)
        e.release(mark)
        #expect(e.position(of: mark) == nil)
    }

    @Test func promptMarksCarryCommandAndStatus() {
        let e = engine(80)
        let r = e.process("\u{1b}]133;A\u{7}> \u{1b}]133;B\u{7}ls\r\n\u{1b}]133;C;cmdline_url=ls%20-l\u{7}out\r\n\u{1b}]133;D;3\u{7}")
        #expect(r.events == [.promptStarted, .inputStarted, .commandStarted("ls -l"), .commandEnded(status: 3)])
        let row = e.snapshot().rows[0]
        #expect(row.cells[0].content == .prompt)
        #expect(row.cells[2].content == .input)
        #expect(e.snapshot().rows[1].cells[0].content == .output)
    }

    @Test func answersWhatFishAsks() {
        let e = engine()
        #expect(String(decoding: e.process("\u{1b}[0c").reply, as: UTF8.self).hasPrefix("\u{1b}[?"))
        #expect(String(decoding: e.process("\u{1b}[6n").reply, as: UTF8.self) == "\u{1b}[1;1R")
        #expect(String(decoding: e.process("\u{1b}[>0q").reply, as: UTF8.self).contains("Mint test"))
        #expect(String(decoding: e.process("\u{1b}P+q696e646e\u{1b}\\").reply, as: UTF8.self).hasPrefix("\u{1b}P1+r"))
    }

    @Test func kittyKeysOnlyWhenAskedFor() {
        let e = engine()
        let key = TerminalKey(code: TerminalKey.code(macKeyCode: 0x24), modifiers: .shift)
        let i = TerminalKey(code: TerminalKey.code(macKeyCode: 0x22), modifiers: .control, text: "i", unshifted: "i")
        #expect(e.encode(i, optionAsAlt: .left) == Data([9]))
        e.process("\u{1b}[=1u")
        #expect(String(decoding: e.encode(i, optionAsAlt: .left), as: UTF8.self) == "\u{1b}[105;5u")
        #expect(String(decoding: e.encode(key, optionAsAlt: .left), as: UTF8.self) == "\u{1b}[13;2u")
    }

    @Test func optionIsAltOrTypes() {
        let e = engine()
        let left = TerminalKey(code: TerminalKey.code(macKeyCode: 0x03), modifiers: .option, text: "f", unshifted: "f")
        #expect(e.encode(left, optionAsAlt: .left) == Data([0x1b, 0x66]))
        let right = TerminalKey(code: TerminalKey.code(macKeyCode: 0x03), modifiers: [.option, .rightOption], consumed: .option, text: "\u{192}", unshifted: "f")
        #expect(String(decoding: e.encode(right, optionAsAlt: .left), as: UTF8.self) == "\u{192}")
    }

    @Test func pastesCannotEscapeTheirBrackets() {
        let e = engine()
        #expect(!TerminalEngine.isSafeToPaste("rm x\n"))
        #expect(TerminalEngine.isSafeToPaste("rm x"))
        e.process("\u{1b}[?2004h")
        let bytes = String(decoding: e.encodePaste("a\u{1b}[201~b\n"), as: UTF8.self)
        #expect(bytes.hasPrefix("\u{1b}[200~") && bytes.hasSuffix("\u{1b}[201~"))
        #expect(bytes.components(separatedBy: "\u{1b}[201~").count == 2)
    }

    @Test func clipboardIsWrittenWhenAllowedAndNeverRead() {
        let e = engine()
        #expect(e.process("\u{1b}]52;c;aGk=\u{7}").events == [.clipboardWrite("hi")])
        #expect(!String(decoding: e.process("\u{1b}]52;c;?\u{7}").reply, as: UTF8.self).contains("aGk"))
        e.setAllowsClipboardWrite(false)
        #expect(e.process("\u{1b}]52;c;aGk=\u{7}").events.isEmpty)
    }

    @Test func framesHoldOnlyWhatChanged() throws {
        let e = engine()
        e.process("one\r\ntwo")
        #expect(try #require(e.nextFrame()).rows.count == 5)
        e.process("!")
        let frame = try #require(e.nextFrame())
        #expect(!frame.isFull)
        #expect(frame.rows.keys.contains(1) && !frame.rows.keys.contains(3))
        #expect(frame.cursor?.column == 4)
    }

    @Test func links() {
        let e = engine()
        e.process("\u{1b}]8;;https://example.com\u{1b}\\here\u{1b}]8;;\u{1b}\\ no")
        #expect(e.link(at: ScreenPosition(row: 0, column: 1)) == "https://example.com")
        #expect(e.link(at: ScreenPosition(row: 0, column: 5)) == nil)
    }
}
