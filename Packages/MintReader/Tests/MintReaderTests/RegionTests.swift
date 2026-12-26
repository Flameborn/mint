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

    /// Moving by lines stays in the column, also over lines that end before it.
    @Test func linesKeepTheColumn() {
        let r = review(["NAME    STATUS", "web-1   Running", "short", "", "\u{65E5}\u{672C}\u{8A9E}\u{65E5}\u{672C}", "web-22  Failed"])
        _ = r.moveWord(1)
        #expect(r.moveLine(1) == "web dash 1 Running")
        #expect(r.word() == "Running")
        _ = r.moveCharacter(1)
        #expect(r.moveLine(1) == "short")
        #expect(r.word() == "blank")
        _ = r.moveLine(1)
        _ = r.moveLine(1)
        // The second half of a wide character is not a place of its own.
        #expect(r.position.column == 8)
        _ = r.moveLine(1)
        #expect(r.position.column == 9 && r.word() == "Failed")
        #expect(r.moveLine(-3) == "short")
        #expect(r.moveCharacter(-1) == "t")
        _ = r.moveLine(1)
        #expect(r.moveCharacter(-1).hasSuffix("space") && r.position.column == 0)
        #expect(r.moveCharacter(-1).hasPrefix("Start, "))
    }

    /// Lines after a command are read from their start, though its line is entered behind the prompt.
    @Test func linesAfterACommandStartAtTheirStart() {
        let r = review(["\u{1b}]133;A\u{7}prompt> \u{1b}]133;B\u{7}ls\u{1b}]133;C\u{7}", "one two three"])
        _ = r.moveToBottom()
        _ = r.moveCommand(-1)
        #expect(r.position.column == 8)
        _ = r.moveLine(1)
        #expect(r.word() == "one")
    }

    private func review(_ lines: [String]) -> ReviewCursor {
        let e = TerminalEngine(columns: 80, rows: 14, scrollbackLines: 10, version: "t")
        e.process(lines.joined(separator: "\r\n") + "\r\n")
        let r = ReviewCursor(engine: e)
        _ = r.moveToTop()
        return r
    }

    private static let december = [
        "   December 2026      ", "Su Mo Tu We Th Fr Sa  ", "       1  2  3  4  5  ", " 6  7  8  9 10 11 12  ",
        "13 14 15 16 17 18 19  ", "20 21 22 23 24 25 26  ", "27 28 29 30 31        ", "                      ",
    ]

    /// `cal`, also below a command line that the shell did not mark.
    @Test(arguments: [[], ["~> cal"], ["me@mac mint % cal"]]) func daysOfAMonthAreCells(_ before: [String]) {
        let r = review(before + Self.december)
        if !before.isEmpty { #expect(r.moveCell(across: 0, down: 1) == "December 2026") }
        #expect(r.moveCell(across: 1, down: 0) == "End")
        #expect(r.moveCell(across: -1, down: 0) == "Start")
        #expect(r.moveCell(across: 0, down: 1) == "Su")
        #expect(r.moveCell(across: 1, down: 0) == "Mo")
        #expect(r.moveCell(across: 0, down: 1) == "blank")
        #expect(r.moveCell(across: 1, down: 0) == "Tu, 1")
        #expect(r.moveCell(across: 0, down: 1) == "8")
        #expect(r.moveCell(across: 1, down: 0) == "We, 9")
        #expect(r.moveCell(across: 1, down: 0) == "Th, 10")
        for expected in ["3", "Th", "December 2026"] { #expect(r.moveCell(across: 0, down: -1) == expected) }
        #expect(r.moveCell(across: 0, down: 1) == "Th")
    }

    /// The title of every month, however it stands over the days.
    @Test func everyMonthIsATitle() {
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        for name in names {
            let title = "\(name) 2026"
            let r = review([String(repeating: " ", count: (20 - title.count) / 2) + title] + Self.december.dropFirst())
            _ = r.moveLine(3)
            #expect(r.moveCell(across: 1, down: 0) == "Mo, 7", "\(name)")
        }
    }

    @Test func monthsSideBySide() {
        let r = review([
            "                            2026",
            "      January               February               March          ",
            "Su Mo Tu We Th Fr Sa  Su Mo Tu We Th Fr Sa  Su Mo Tu We Th Fr Sa  ",
            "             1  2  3   1  2  3  4  5  6  7   1  2  3  4  5  6  7  ",
            " 4  5  6  7  8  9 10   8  9 10 11 12 13 14   8  9 10 11 12 13 14  ",
        ])
        _ = r.moveLine(4)
        #expect((0..<20).map { _ in r.moveCell(across: 1, down: 0) } == (["Mo, 5", "Tu, 6", "We, 7", "Th, 8", "Fr, 9", "Sa, 10"]
            + ["Su, 8", "Mo, 9", "Tu, 10", "We, 11", "Th, 12", "Fr, 13", "Sa, 14"] + ["Su, 8", "Mo, 9", "Tu, 10", "We, 11", "Th, 12", "Fr, 13", "Sa, 14"]))
        #expect(r.moveCell(across: 1, down: 0) == "End")
    }

    /// A name wider than the column below it does not make its line a title.
    @Test func columnNamesOfTwoWordsStayTogether() {
        let r = review(["Permissions Size User  Date Modified Name", ".rw-r--r--  1.2k erion 26 Dec 10:00  a", ".rw-r--r--   12k erion 25 Dec 11:00  b", ".rw-r--r--  120k erion 24 Dec 12:00  c"])
        _ = r.moveLine(1)
        for _ in 0..<2 { _ = r.moveCell(across: 1, down: 0) }
        #expect(r.moveCell(across: 1, down: 0) == "Date Modified, 26 Dec 10:00")
    }
}
