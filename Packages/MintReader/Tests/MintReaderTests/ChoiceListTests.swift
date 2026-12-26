import Foundation
import MintCore
@testable import MintReader
import MintTerminal
import Testing

/// Drawn as the real programs did it: Claude Code 2.1.358, and the setup of rea-agents 7.2.0 (clack).
@MainActor
struct ChoiceListTests {
    private static let running = "\r\n\u{1b}]133;C\u{7}"
    private static let shell = "\u{1b}]133;D;0\u{7}" + prompt

    // MARK: Claude Code

    private static let trust = "\u{1b}[?25l\r\n\u{1b}[2GTrust\u{1b}[8Gthis\u{1b}[13Gfolder?\r\n\r\n"
        + "\u{1b}[2G\u{1b}[38;2;177;185;249m\u{276F}\u{1b}[4GNo,\u{1b}[8Gexit\u{1b}[39m\r\n\u{1b}[4GYes,\u{1b}[9GI\u{1b}[11Gtrust\u{1b}[17Git\r\n\r\n"
        + "\u{1b}[2G\u{1b}[38;2;168;168;168menter\u{1b}[8Gto\u{1b}[11Gconfirm\u{1b}[39m\r\n\u{1b}[1C\u{1b}[4A"
    private static let trustDown = "\u{1b}[1D\u{1b}[4B\r\u{1b}[1C\u{1b}[4A \u{1b}[4GNo, exit\r\u{1b}[1C\u{1b}[1B\u{1b}[38;2;177;185;249m\u{276F}\u{1b}[4GYes, I trust it\u{1b}[39m\r\r\n\r\n\r\n\u{1b}[1C\u{1b}[3A"
    private static let trustUp = "\u{1b}[1D\u{1b}[3B\r\u{1b}[1C\u{1b}[4A\u{1b}[38;2;177;185;249m\u{276F}\u{1b}[4GNo, exit\r\u{1b}[1C\u{1b}[1B\u{1b}[39m \u{1b}[4GYes, I trust it\r\r\n\r\n\r\n\u{1b}[1C\u{1b}[4A"

    @Test(arguments: [true, false]) func pointerThatTakesTheCursorAlong(isMarked: Bool) {
        let r = Reading(isMarked ? prompt + "claude" : "$ claude")
        #expect(r.after(.enter, (isMarked ? Self.running : "\r\n") + Self.trust)
            == ["Trust this folder?", "\u{276F} No, exit", "Yes, I trust it", "enter to confirm", "Selected: No, exit"])
        #expect(r.after(.down, Self.trustDown) == ["Yes, I trust it"])
        #expect(r.after(.up, Self.trustUp) == ["No, exit"])
        #expect(r.after(.down, Self.trustDown) == ["Yes, I trust it"])
        #expect(r.after(nil, "") == [])
    }

    @Test func pointerInAListThatScrolls() {
        func list(_ first: Int, _ chosen: Int) -> String {
            "\u{1b}[H" + (first..<first + 3).map { ($0 == chosen ? "\u{276F} " : "  ") + "Item \($0)\u{1b}[K\r\n" }.joined()
        }
        let r = Reading("\u{1b}[?25l" + list(1, 2))
        #expect(r.after(.down, list(1, 3)) == ["Item 3"])
        #expect(r.after(.down, list(2, 4)) == ["Item 4"])
        #expect(r.after(.up, list(2, 3)) == ["Item 3"])
    }

    @Test func promptsThatBeginWithAPointerAreNoList() {
        let r = Reading("\u{276F} ")
        #expect(r.after(.character, "l") == ["l"])
        #expect(r.after(.up, "\r\u{1b}[K\u{276F} make") == ["\u{276F} make"])
        #expect(r.after(.enter, "\r\nmade\r\n\u{276F} ") == ["made", "\u{276F}"])
    }

    // MARK: clack

    private static let names = ["Claude Code", "Desktop", "Codex", "Cursor", "Cline"]

    private static func rows(_ chosen: Int, _ shown: Range<Int>, on: Set<Int> = []) -> String {
        shown.map { i in
            let box = on.contains(i) ? "\u{1b}[32m\u{25FC}\u{1b}[39m" : i == chosen ? "\u{1b}[36m\u{25FB}\u{1b}[39m" : "\u{1b}[2m\u{25FB}\u{1b}[22m"
            return "\u{1b}[36m\u{2502}\u{1b}[39m  \(box) " + (i == chosen ? "\(names[i]) \u{1b}[2m(Not detected)\u{1b}[22m" : "\u{1b}[2m\(names[i])\u{1b}[22m") + "\r\n"
        }.joined() + "\u{1b}[36m\u{2514}\u{1b}[39m\r\n"
    }

    private func setup(rows count: Int = 12) -> Reading {
        let r = Reading(rows: count, prompt + "rea setup")
        let said = r.after(.enter, Self.running + "REA setup\r\n\u{1b}[?25l\u{1b}[36m\u{25C6}\u{1b}[39m  Which agents?\r\n" + Self.rows(0, 0..<3))
        #expect(said.first == "REA setup")
        #expect(said.last == "Selected: Claude Code (Not detected), not checked")
        return r
    }

    private static let up = "\u{1b}[999D\u{1b}[4A\u{1b}[J"

    @Test(arguments: [12, 7]) func hintMovesWithTheChosenItem(rows: Int) {
        let r = setup(rows: rows)
        #expect(r.after(.down, Self.up + Self.rows(1, 0..<3)) == ["Desktop (Not detected), not checked"])
        #expect(r.after(.character, Self.up + Self.rows(1, 0..<3, on: [1])) == ["checked"])
        #expect(r.after(.down, Self.up + Self.rows(2, 0..<3, on: [1])) == ["Codex (Not detected), not checked"])
        // The list scrolls under it.
        #expect(r.after(.down, Self.up + Self.rows(3, 1..<4, on: [1])) == ["Cursor (Not detected), not checked"])
        #expect(r.after(.down, Self.up + Self.rows(4, 2..<5, on: [1])) == ["Cline (Not detected), not checked"])
        #expect(r.after(.up, Self.up + Self.rows(3, 2..<5, on: [1])) == ["Cursor (Not detected), not checked"])
        #expect(r.after(.up, Self.up + Self.rows(2, 1..<4, on: [1])) == ["Codex (Not detected), not checked"])
        #expect(r.after(.up, Self.up + Self.rows(1, 1..<4, on: [1])) == ["Desktop (Not detected), checked"])
        #expect(r.after(.character, Self.up + Self.rows(1, 1..<4)) == ["not checked"])
    }

    private static let cancelled = "\u{1b}[999D\u{1b}[5A\u{1b}[J\u{1b}[31m\u{25A0}\u{1b}[39m  Which agents?\r\n\u{2502}  \u{1b}[9m\u{1b}[2mClaude Code\u{1b}[22m\u{1b}[29m\r\n\u{2502}\r\n"
        + "\u{1b}[?25h\u{2514}  \u{1b}[31mSetup cancelled.\u{1b}[39m\r\n\r\n"

    @Test func cancellingReadsTheMessageAndThePrompt() {
        // All at once, the prompt later, and all of it long after the key.
        #expect(setup().after(.other, Self.cancelled + Self.shell) == ["\u{2514}  Setup cancelled.", "~>"])
        let r = setup()
        #expect(r.after(.other, Self.cancelled) == ["\u{2514}  Setup cancelled."])
        #expect(r.after(nil, Self.shell) == ["~>"])
        #expect(setup().after(nil, Self.cancelled + Self.shell) == ["\u{2514}  Setup cancelled.", "~>"])
    }

    @Test func lastWordsLongerThanTheList() {
        let lines = (1...6).map { "note \($0)" }
        #expect(setup().after(.other, "\u{1b}[999D\u{1b}[4A\u{1b}[J\u{1b}[?25h" + lines.joined(separator: "\r\n") + "\r\n" + Self.shell) == lines + ["~>"])
        // Without a list, output goes on as usual.
        let r = Reading(prompt + "npm i")
        _ = r.after(.enter, Self.running + "\u{1b}[?25lone\r\n")
        #expect(r.after(nil, "one\r\n\u{1b}[?25h" + Self.shell) == ["one", "~>"])
    }

    @Test func buttonsInOneLine() {
        func buttons(_ yes: Bool) -> String {
            "\u{2502}  " + (yes ? "\u{25CF} Yes, go on / \u{1b}[2m\u{25CB} No\u{1b}[22m" : "\u{1b}[2m\u{25CB} Yes, go on\u{1b}[22m / \u{25CF} No")
        }
        let r = setup()
        #expect(r.after(.enter, "\u{1b}[999D\u{1b}[5A\u{1b}[J\u{25C7}  Which agents?\r\n\u{2502}  none\r\n\u{25C6}  Continue anyway?\r\n" + buttons(false) + "\r\n")
            == ["\u{2502}  none", "\u{25C6}  Continue anyway?", "\u{2502}  \u{25CB} Yes, go on / \u{25CF} No", "Selected: No"])
        #expect(r.after(.left, "\u{1b}[1A\r\u{1b}[2K" + buttons(true) + "\r\n") == ["Yes, go on"])
        #expect(r.after(.right, "\u{1b}[1A\r\u{1b}[2K" + buttons(false) + "\r\n") == ["No"])
    }
}
