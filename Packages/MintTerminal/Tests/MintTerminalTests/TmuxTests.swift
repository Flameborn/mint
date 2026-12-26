import Foundation
@testable import MintTerminal
import Synchronization
import Testing

private final class Record: Sendable {
    let events = Mutex<[TmuxControl.Event]>([]), sent = Mutex("")
    func control(isAlone: @escaping @Sendable () -> Bool = { false }) -> TmuxControl {
        TmuxControl(output: { data in self.sent.withLock { $0 += String(decoding: data, as: UTF8.self) } }, isAlone: isAlone) { event in self.events.withLock { $0.append(event) } }
    }
}

private extension TmuxControl {
    @discardableResult func process(_ text: String) -> String? {
        Data(text.utf8).withUnsafeBytes { process($0) }.map { String(decoding: $0, as: UTF8.self) }
    }
}

private final class FakeTerminal: TerminalConnection {
    let written = Mutex("")
    func write(_ data: Data) { written.withLock { $0 += String(decoding: data, as: UTF8.self) } }
    func resize(columns: Int, rows: Int, width: Int, height: Int) {}
    var inputMode: InputMode? { nil }
    var foregroundProcess: pid_t? { 5 }
    var foregroundProgram: String? { "tmux" }
    func hangUp() {}
}

struct TmuxTests {
    private let hello = "%begin 1 10 0\r\n%end 1 10 0\r\n"

    @Test func layouts() throws {
        let one = try #require(TmuxLayout("b25d,80x24,0,0,3"))
        #expect(one.shape == .pane(3) && one.columns == 80 && one.rows == 24)
        let two = try #require(TmuxLayout("8205,80x24,0,0{40x24,0,0,0,39x24,41,0[39x12,41,0,1,39x11,41,13,12]}"))
        #expect(two.panes.map(\.id) == [0, 1, 12] && two.panes.map(\.rows) == [24, 12, 11])
        guard case .group(true, let parts) = two.shape, case .group(false, _) = parts[1].shape else { throw CancellationError() }
        for bad in ["", "x", "b,80x24", "b,80x24,0,0", "b,80x24,0,0{40x24,0,0,1}", "b,80x24,0,0{40x24,0,0,1,39x24,41,0,1}", "b,80x24,0,0{40x24,0,0,1,39x24,41,0,2]", "b,99999999999x2,0,0,1",
                    "b,80x24,0,0,1 rm", "b," + String(repeating: "80x24,0,0{", count: 1000)] { #expect(TmuxLayout(bad) == nil, "\(bad.prefix(60))") }
    }

    @Test func notificationsAndReplies() {
        let record = Record(), control = record.control(), replies = Mutex<[String]>([])
        #expect(control.process(hello) == nil)
        control.send(["one", "two"]) { blocks, problem in replies.withLock { $0.append("\(blocks?.map { $0.map { String(decoding: $0, as: UTF8.self) } } ?? []) \(problem)") } }
        control.send("three") { blocks, problem in replies.withLock { $0.append("\(blocks == nil) \(problem)") } }
        #expect(record.sent.withLock { $0 } == "one ; two\nthree\n")
        // A block of another cause between them, a line in a block that looks like a notification.
        control.process("%session-changed $1 my work\n%begin 2 11 1\na\n%window-add @9\n%end 2 11 1\n%begin 2 12 0\n%end 2 12 0\n%begin 2 13 1\n%end 2 13 1\n%begin 2 14 1\nparse error\n%error 2 14 1\n")
        #expect(replies.withLock { $0 } == ["[[\"a\", \"%window-add @9\"], []] ", "true parse error"])
        control.process("%window-add @2\n%window-renamed @2 a b\u{7}\n%window-close @2\n%window-add 2;rm\n%unknown x\n%layout-change @2 b25d,80x24,0,0{40x24,0,0,0,39x24,41,0,1} a87e,80x24,0,0,1 *Z\n")
        #expect(record.events.withLock { Array($0.prefix(5)) } == [.started, .sessionChanged(id: 1, "my work"), .windowAdded(2), .windowRenamed(2, "a b"), .windowClosed(2)])
        guard case .layout(2, let all, let shown, true) = record.events.withLock({ $0.last! }) else { Issue.record("no layout"); return }
        #expect(all.panes.count == 2 && shown.panes.map(\.id) == [1])
        #expect(control.process("%exit server exited\n\u{1b}\\$ ") == "\u{1b}\\$ ")
        #expect(record.events.withLock { $0.last } == .ended(reason: "server exited"))
    }

    @Test func lostConnections() {
        // ssh's last words, then in the middle of a reply the shell's prompt.
        let first = Record(), one = first.control()
        one.process(hello)
        #expect(one.process("client_loop: send disconnect: Broken pipe\r\n$ ") == "client_loop: send disconnect: Broken pipe\r\n$ ")
        #expect(first.events.withLock { $0.last } == .ended(reason: "the connection was lost"))
        let second = Record(), two = second.control(isAlone: { true })
        #expect(two.process("%begin 1 10 0\n\u{1b}[1m$ ") == "\u{1b}[1m$ ")
        let third = Record(), three = third.control(), failed = Mutex(false)
        three.process(hello)
        three.send("x") { blocks, _ in failed.withLock { $0 = blocks == nil } }
        three.abort()
        #expect(three.process("$ ") == "$ " && failed.withLock { $0 })
        three.send("y")
        #expect(third.sent.withLock { $0 } == "x\n")
    }

    @Test func outputAndKeysOfPanes() {
        let record = Record(), control = record.control(), engine = TerminalEngine(columns: 80, rows: 24, scrollbackLines: 1000, version: "Mint test"), titles = Mutex<[TerminalEvent]>([])
        let pane = TmuxPane(id: 4, control: control, engine: engine, columns: 20, rows: 5) { events in titles.withLock { $0 += events } }
        control.process(hello)
        // On the screen that is fetched, so not twice.
        control.process("%output %4 early\n")
        let done = Mutex(false)
        pane.fill(historyLines: 100) { done.withLock { $0 = true } }
        control.process("%begin 1 1 1\n2,2,1,0,,,1,1,0,1,0,0,0,0,0,4,20,5,/dev/ttys999,-zsh\n%end 1 1 1\n%begin 1 2 1\nold 1\nold 2\n%end 1 2 1\n%begin 1 3 1\n\u{1b}[31mred\u{1b}[39m\n$ \n\n\n\n%end 1 3 1\n%begin 1 4 1\n\n%end 1 4 1\n")
        #expect(done.withLock { $0 } && engine.rows(0..<4).map(\.trimmedText) == ["old 1", "old 2", "red", "$"])
        #expect(engine.cursor == ScreenPosition(row: 3, column: 2) && engine.usesBracketedPaste && pane.shell == "zsh" && pane.foregroundProgram == nil)
        control.process("%output %4 a\\134b\\033[1m\u{e9}\\033kname\\033\\134!\\033]0;title\\007\n%output %5 other\n%extended-output %4 12 : c : d\n%subscription-changed mint $0 @0 0 %4 : /dev/ttys999 vim\n")
        #expect(engine.rows(3..<4)[0].trimmedText == "$ a\\b\u{e9}!c : d" && titles.withLock { $0.contains(.titleChanged("title")) } && pane.foregroundProgram == "vim")
        record.sent.withLock { $0 = "" }
        pane.write(Data("a;\u{e9}\r".utf8))
        #expect(record.sent.withLock { $0 } == "send-keys -t %4 -H 61 3b c3 a9 d\n")
        pane.write(Data(repeating: 65, count: 1000))
        #expect(record.sent.withLock { $0.split(separator: "\n").count } == 4)
        // Resized before the output that follows.
        control.process("%layout-change @0 b,10x5,0,0,4 b,10x5,0,0,4 *\n%output %4 \\015\\0120123456789x\n")
        #expect(engine.rows(engine.cursor.row..<engine.cursor.row + 1)[0].trimmedText == "x")
    }

    @Test func alternateScreen() {
        let record = Record(), control = record.control(), engine = TerminalEngine(columns: 80, rows: 24, scrollbackLines: 1000, version: "Mint test")
        let pane = TmuxPane(id: 1, control: control, engine: engine, columns: 20, rows: 3) { _ in }
        control.process(hello)
        pane.fill(historyLines: 100) {}
        control.process("%begin 1 1 1\n1,0,2,1,4,1,0,0,0,0,0,0,0,0,0,2,20,3,/dev/ttys999,vim\n%end 1 1 1\n%begin 1 2 1\nold\n%end 1 2 1\n%begin 1 3 1\nfile\n~\nline 1\n%end 1 3 1\n%begin 1 4 1\none\n$ vi\n\n%end 1 4 1\n")
        #expect(engine.isAlternateScreen && engine.snapshot().rows.map(\.trimmedText) == ["file", "~", "line 1"] && engine.snapshot().cursorRow == 2 && !engine.snapshot().cursorIsVisible)
        control.process("%output %1 \\033[?1049l\n")
        #expect(engine.rows(0..<3).map(\.trimmedText) == ["old", "one", "$ vi"] && engine.cursor == ScreenPosition(row: 2, column: 4))
    }

    /// However the bytes are cut, and the terminal is the shell's again afterwards.
    @Test func startAndEndInTheStream() {
        let text = "$ tmux\u{1b}[0m\u{1b}P1\r\n\u{1b}\u{1b}P1000p\(hello)%window-add @1\r\n%exit\r\n\u{1b}\\back \u{1b}P1000p\(hello)%exit\n$ "
        for size in [1, 2, 3, 5, 8, 1000] {
            let terminal = FakeTerminal(), stream = TmuxStream(terminal), record = Record(), bytes = Array(text.utf8)
            var plain = ""
            for start in stride(from: 0, to: bytes.count, by: size) {
                Array(bytes[start..<min(start + size, bytes.count)]).withUnsafeBytes {
                    stream.process($0, plain: { plain += String(decoding: $0, as: UTF8.self) }) { _, _ in
                        stream.write(Data("before ".utf8))
                        return record.control()
                    }
                }
            }
            #expect(plain == "$ tmux\u{1b}[0m\u{1b}P1\r\n\u{1b}\u{1b}\\back $ ", "\(size)")
            #expect(record.events.withLock { $0 } == [.started, .windowAdded(1), .ended(reason: ""), .started, .ended(reason: "")])
        }
        let terminal = FakeTerminal(), stream = TmuxStream(terminal)
        Array("\u{1b}P1000p".utf8).withUnsafeBytes { stream.process($0, plain: { _ in }) { _, _ in Record().control() } }
        stream.write(Data("lost".utf8))
        #expect(terminal.written.withLock { $0 } == "")
    }
}
