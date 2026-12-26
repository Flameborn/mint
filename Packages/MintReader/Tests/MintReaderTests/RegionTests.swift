import Foundation
import MintCore
@testable import MintReader
import MintTerminal
import Testing

@MainActor
struct RegionTests {
    /// Two panes side by side, with a line below the right one and a status bar, as tmux draws them.
    private func panes(_ right: [String], clock: String = "12:00") -> String {
        var text = "\u{1b}[H"
        for i in 0..<6 {
            let l = "left \(i)".padding(toLength: 19, withPad: " ", startingAt: 0)
            let r = i == 4 ? String(repeating: "\u{2500}", count: 20) : i == 5 ? "below" : right[i]
            text += l + (i == 4 ? "\u{251C}" : "\u{2502}") + r + "\u{1b}[K\r\n"
        }
        return text + "\u{1b}[30;42m" + "[0] \(clock)".padding(toLength: 40, withPad: " ", startingAt: 0) + "\u{1b}[0m\u{1b}[1;22H"
    }

    @Test func findsPanes() {
        let e = TerminalEngine(columns: 40, rows: 7, scrollbackLines: 10, version: "t")
        e.process("\u{1b}[?1049h" + panes(["a", "b", "c", "d"]))
        let screen = e.snapshot()
        #expect(ScreenRegion.around(row: 1, column: 25, in: screen) == ScreenRegion(rows: 0..<4, columns: 20..<40))
        #expect(ScreenRegion.around(row: 1, column: 3, in: screen).columns == 0..<19)
        #expect(ScreenRegion.around(row: 5, column: 30, in: screen).text(screen) == ["below"])
    }

    @Test func followsOnePartAndSilencesAnother() {
        let r = Reading(columns: 40, rows: 7, "\u{1b}[?1049h" + panes(["a", "b", "c", "d"]))
        #expect(r.after(nil, panes(["a", "b", "c", "x"], clock: "12:01")) == [])
        r.reader.follow(ScreenRegion.around(row: 1, column: 25, in: r.engine.snapshot()))
        #expect(r.after(nil, panes(["a", "b", "c", "y"], clock: "12:02")) == ["y"])
        // Scrolled by one: only what is new.
        #expect(r.after(nil, panes(["b", "c", "y", "z"], clock: "12:03")) == ["z"])
        r.reader.follow(ScreenRegion(rows: 0..<7, columns: 0..<40))
        r.reader.silence([ScreenRegion(rows: 6..<7, columns: 0..<40)])
        #expect(r.after(nil, panes(["b", "c", "y", "z"], clock: "12:04")) == [])
        #expect(r.after(nil, panes(["b", "c", "y", "new"], clock: "12:05")).count == 1)
    }

    /// A shell in the left of two tmux panes, which draws the lines of both.
    private func tmux(_ left: [String]) -> String {
        "\u{1b}[H" + (0..<7).map { ($0 < left.count ? left[$0] : "").padding(toLength: 19, withPad: " ", startingAt: 0) + "\u{2502}right \($0)\u{1b}[K\r\n" }.joined()
            + "[0] zsh\u{1b}[K\u{1b}[\(left.count);\(left.last!.count + 1)H"
    }

    @Test func commandsInTmuxAreReadInTheirPane() {
        let r = Reading(columns: 40, rows: 8, "\u{1b}[?1049h" + tmux(["> "]))
        #expect(r.after(.character, tmux(["> l"])) == ["l"])
        #expect(r.after(.enter, tmux(["> l", "one", "two", "> "])) == ["one", "two", ">"])
        // Output that comes later, scrolls, and has the same line twice.
        #expect(r.after(.character, tmux(["> l", "one", "two", "> x"])) == ["x"])
        #expect(r.after(.enter, tmux(["> l", "one", "two", "> x", "a"])) == ["a"])
        #expect(r.after(nil, tmux(["one", "two", "> x", "a", "a", "b", "> "])) == ["a", "b", ">"])
        // More than a screen.
        #expect(r.after(.enter, tmux(["4", "5", "6", "7", "8", "9", "> "])) == ["4", "5", "6", "7", "8", "9", ">"])
        // After another key, what changes by itself stays unread.
        #expect(r.after(.character, tmux(["4", "5", "6", "7", "8", "9", "> y"])) == ["y"])
        #expect(r.after(nil, tmux(["5", "6", "7", "8", "9", "> y", "z"])) == [])
    }

    @Test func linesBeingWrittenInAProgramAreReadWhenDone() {
        let r = Reading(columns: 40, rows: 8, "\u{1b}[?1049h\u{1b}[H> run")
        #expect(r.after(.enter, "\r\n10%") == ["10%"])
        #expect(r.after(nil, "\r20%") == ["20%"])
        #expect(r.after(nil, "\rabc") == [])
        #expect(r.after(nil, "\rdone\r\n> ") == ["done", ">"])
        // Return that only moves the cursor answers with the line.
        #expect(r.after(.enter, "\u{1b}[H") == ["> run"])
        #expect(r.after(.enter, "\r\n") == ["done"])
    }

    @Test func tables() {
        let e = TerminalEngine(columns: 50, rows: 10, scrollbackLines: 10, version: "t")
        e.process("NAME       STATUS     AGE\r\nweb-1      Running    5d\r\nweb-22     Failed     12h\r\n\r\nnot a table here\r\n")
        let r = ReviewCursor(engine: e)
        _ = r.moveToTop()
        #expect(r.moveCell(across: 0, down: 1) == "web dash 1")
        #expect(r.moveCell(across: 1, down: 0) == "STATUS, Running")
        #expect(r.moveCell(across: 0, down: 1) == "Failed")
        #expect(r.moveCell(across: 1, down: 0) == "AGE, 12h")
        #expect(r.moveCell(across: 1, down: 0) == "End")
        #expect(r.moveCell(across: 0, down: 1) == "Bottom")
        _ = r.moveLine(2)
        #expect(r.moveCell(across: 1, down: 0) == "No table")
    }
}
