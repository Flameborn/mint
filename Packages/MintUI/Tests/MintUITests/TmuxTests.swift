import AppKit
import MintCore
import MintSpeech
import MintTerminal
@testable import MintUI
import Testing

let tmuxPath = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux"].first { FileManager.default.isExecutableFile(atPath: $0) }

/// With the real tmux, on a socket of the test's own and without the user's configuration.
@MainActor @Suite(.serialized, .enabled(if: tmuxPath != nil))
struct TmuxTests {
    private func tmux(_ socket: String, _ arguments: String...) -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tmuxPath!)
        process.arguments = ["-L", socket] + arguments
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor private final class Tabs { var all: [TerminalWindowController] = [] }

    private func run(_ test: @MainActor (LiveSession, Tabs, _ socket: String, _ attach: String) async throws -> Void) async throws {
        TerminalWindowController.showsWindows = false
        let socket = "mint-test-\(UUID().uuidString.prefix(8))", tabs = Tabs()
        defer { _ = tmux(socket, "kill-server") }
        try await LiveSession.run { live in
            live.window.adoptTab = { [unowned tabs] new, _ in
                tabs.all.append(new)
                new.onClose = { closed in tabs.all.removeAll { $0 === closed } }
            }
            try await test(live, tabs, socket, "SHELL=/bin/zsh \(tmuxPath!) -L \(socket) -f /dev/null -CC new-session -A -s work")
        }
    }

    private func screen(_ session: TerminalSession) -> [String] { session.engine.rows(0..<session.engine.totalRows).map(\.trimmedText).filter { !$0.isEmpty } }

    @Test func tabsPanesAndDetaching() async throws {
        try await run { live, tabs, socket, attach in
            #expect(live.session.run(attach) == nil)
            try await live.wait("the first tab") { live.said.contains("tmux session work, 1 tab") }
            let first = try #require(tabs.all.first)
            try await live.wait("a prompt") { first.session.tmuxPane?.shell == "zsh" && !self.screen(first.session).isEmpty }
            #expect(live.window.runningPrograms.isEmpty && first.runningPrograms.isEmpty)

            // What is typed is run, and its output is read.
            first.session.isActive = true
            first.session.type("echo $((6*7)) caf\u{e9}; echo 'a;b' '#{x}'")
            try await live.wait("the output") { live.said.contains("42 caf\u{e9}") && live.said.contains { $0.contains("a;b") } }

            // A password prompt, in whatever words.
            first.session.type("stty -echo; printf 'Number: '; read x; stty echo")
            try await live.wait("a password prompt") { first.session.isReadingPassword }
            first.session.type("a")
            try await live.wait("no password prompt") { !first.session.isReadingPassword }

            // The size is what fits.
            try await live.wait("the size") { self.tmux(socket, "display-message", "-p", "-t", "work", "#{window_width}x#{window_height}") == { "\($0.columns)x\($0.rows)" }(first.roomForTmux(first.tmux!.window.layout)) }
            #expect(first.terminal.columns > 50 && first.terminal.preferredSize(columns: first.terminal.columns, rows: first.terminal.rows).width <= first.window!.contentView!.bounds.width)

            // A pane, made here.
            first.split(isRow: true)
            try await live.wait("two panes") { first.panes.count == 2 && live.said.contains { $0.hasPrefix("Pane 2 of 2") } }
            try await live.wait("a layout that fits") {
                first.panes.allSatisfy { $0.terminal.preferredSize(columns: $0.terminal.columns, rows: $0.terminal.rows).width <= $0.terminal.frame.width + 0.5 }
                    && first.panes.map(\.terminal.columns).reduce(1, +) == Int(self.tmux(socket, "display-message", "-p", "-t", "work", "#{window_width}"))
            }
            #expect(first.panes.allSatisfy { $0.session.engine.snapshot().rows[0].cells.count == $0.terminal.columns })
            first.goToPane(.left)
            try await live.wait("the pane in tmux") { self.tmux(socket, "display-message", "-p", "-t", "work", "#{pane_index}") == "0" }
            let columns = first.terminal.columns
            first.movePaneEdge(isRow: true, 0.05)
            try await live.wait("the new size") { first.terminal.columns > columns && live.said.last == "\(first.terminal.columns) columns" }
            first.toggleOnlyPane()
            try await live.wait("one pane") { first.panes.contains { $0.terminal.isHidden } && first.terminal.columns > columns * 3 / 2 }
            first.goToPane(by: 1)
            try await live.wait("all panes") { !first.panes.contains { $0.terminal.isHidden } }

            // One that tmux closes, or another program.
            _ = tmux(socket, "kill-pane", "-t", "work:0.1")
            try await live.wait("one pane left") { first.panes.count == 1 && first.tmuxPane(first.active) != nil }

            // A tab, made here, then one made elsewhere and renamed.
            first.newTab()
            try await live.wait("a second tab") { tabs.all.count == 2 }
            _ = tmux(socket, "new-window", "-d", "-t", "work", "-n", "logs")
            try await live.wait("a third tab") { tabs.all.count == 3 && tabs.all.contains { $0.tabName.hasPrefix("logs") } }
            _ = tmux(socket, "kill-window", "-t", "work:logs")
            try await live.wait("two tabs") { tabs.all.count == 2 }

            // Keys go nowhere in the terminal it runs in, and Escape leaves.
            live.session.paste("kill-server\n")
            #expect(live.said.last?.hasPrefix("tmux is open in its own tabs") == true)
            live.session.send(TerminalKey(code: TerminalKey.code(macKeyCode: 53)), kind: .other)
            try await live.wait("the end") { tabs.all.isEmpty && live.said.contains("Detached from tmux") }
            #expect(live.session.tmux == nil && tmux(socket, "list-windows", "-t", "work").split(separator: "\n").count == 2)
            live.session.type("echo back")
            try await live.wait("the shell") { live.said.contains("back") }

            // Again: all is there, and none of it is read.
            let before = live.said.count
            #expect(live.session.run(attach) == nil)
            try await live.wait("the tabs") { live.said.contains("tmux session work, 2 tabs") }
            let again = try #require(tabs.all.first)
            try await live.wait("the old text") { self.screen(again.session).contains("42 caf\u{e9}") }
            again.session.isActive = true
            again.session.type("echo $((7*8))")
            try await live.wait("new output") { live.said.contains("56") }
            #expect(!live.said[before...].contains { $0.contains("42") })
            // It has a shell of before, which is not started again.
            #expect(self.screen(again.session).contains("42 caf\u{e9}"))

            // tmux ends by itself.
            _ = tmux(socket, "kill-server")
            try await live.wait("the end") { tabs.all.isEmpty && live.said.last(where: { $0.hasPrefix("tmux") })?.hasPrefix("tmux has ended") == true }
        }
    }

    /// Mint's scripts are in the panes it opens, and gone from the disk; in others they are not.
    @Test(arguments: ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish"].filter(FileManager.default.isExecutableFile)) func commandsAreToldApart(_ shell: String) async throws {
        try await run { live, tabs, socket, attach in
            let temporary = live.home.appendingPathComponent("temporary"), name = (shell as NSString).lastPathComponent
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            try "export MINE=profile; PS1='tm> '\n".write(to: live.home.appendingPathComponent(name == "zsh" ? ".zshrc" : ".bash_profile"), atomically: true, encoding: .utf8)
            #expect(live.session.run("TMPDIR=\(temporary.path) " + attach.replacingOccurrences(of: "/bin/zsh", with: shell)) == nil)
            try await live.wait("the first tab") { tabs.all.first?.session.tmuxPane?.shell == name }
            let tab = try #require(tabs.all.first)
            @MainActor func check(_ session: TerminalSession, _ code: Int) async throws {
                session.isActive = true
                try await live.wait("a marked prompt", seconds: 15) { session.reader.line.isMarked }
                #expect(session.run("echo \"$MINE$ZDOTDIR$MINT_TMUX$MINT_SSH.\"; sh -c 'exit \(code)'") == nil)
                try await live.wait("the status") { session.lastCommand?.status == code }
                if name != "fish" { try await live.wait("the output") { live.said.contains { $0.hasPrefix("profile") && !$0.contains("mint") } } }
                #expect(session.localFolder != nil)
                try await live.wait("the next prompt") { session.reader.line.isMarked && session.runningCommand == nil }
            }
            try await check(tab.session, 3)
            tab.split(isRow: false)
            try await live.wait("a second pane") { tab.panes.count == 2 && tab.active.session !== tab.panes[0].session }
            try await check(tab.session, 4)
            tab.newTab()
            try await live.wait("a second tab") { tabs.all.count == 2 }
            try await check(tabs.all[1].session, 5)
            #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).filter { !$0.hasPrefix("fish") && !$0.hasPrefix("tmux") } == [])
        }
    }

    /// Output that comes while the main thread is busy is new, not part of what was there.
    @Test func outputRightAfterTheOldText() async throws {
        let session = TerminalSession(settings: MintSettings(), speaker: Speaker(settings: MintSettings()), sounds: SoundPlayer(), columns: 80, rows: 24, version: "0")
        var said: [String] = []
        session.speaker.recorder = { text, _ in said.append(text) }
        session.isActive = true
        let control = TmuxControl(output: { _ in }) { _ in }
        func feed(_ text: String) { _ = Data(text.utf8).withUnsafeBytes { control.process($0) } }
        feed("%begin 1 1 0\n%end 1 1 0\n")
        session.attach(0, of: control, columns: 40, rows: 4, isOld: true)
        feed("%begin 1 2 1\n0,2,1,0\n%end 1 2 1\n%begin 1 3 1\n%end 1 3 1\n%begin 1 4 1\nold text\n$ \n\n\n%end 1 4 1\n%begin 1 5 1\n%end 1 5 1\n%output %0 go\\015\\012new text\\015\\012$ \n")
        for _ in 0..<100 where !said.contains("new text") { try await Task.sleep(for: .milliseconds(20)) }
        #expect(said.contains("new text") && !said.contains("old text"), "\(said)")
        session.close()
    }

    /// Full-screen programs and long pastes.
    @Test func programsAndPastes() async throws {
        try await run { live, tabs, socket, attach in
            #expect(live.session.run(attach) == nil)
            try await live.wait("the first tab") { tabs.all.first?.session.tmuxPane?.shell == "zsh" }
            let tab = try #require(tabs.all.first)
            tab.session.isActive = true
            let text = (0..<3000).map { "line \($0) \u{e9}" }.joined(separator: "\n")
            tab.session.type("cat > \(live.home.path)/pasted")
            try await live.wait("cat") { tab.session.foregroundProgram == "cat" }
            tab.session.paste(text + "\n")
            tab.session.send(TerminalKey(code: TerminalKey.code(macKeyCode: 2), modifiers: .control), kind: .other)
            try await live.wait("the file", seconds: 15) { (try? String(contentsOf: live.home.appendingPathComponent("pasted"), encoding: .utf8)) == text + "\n" }
            tab.session.type("less \(live.home.path)/pasted")
            try await live.wait("less") { tab.session.foregroundProgram == "less" && tab.session.engine.isAlternateScreen && live.said.contains { $0.hasPrefix("line 3 ") } }
            #expect(tab.session.engine.snapshot().rows.first?.trimmedText == "line 0 \u{e9}")
        }
    }

    /// The terminal it runs in closes: tmux and what runs in it go on.
    @Test func closingTheTerminal() async throws {
        try await run { live, tabs, socket, attach in
            #expect(live.session.run(attach) == nil)
            try await live.wait("the first tab") { tabs.all.first?.session.tmuxPane?.shell == "zsh" }
            live.window.close()
            try await live.wait("the end") { tabs.all.isEmpty }
            #expect(tmux(socket, "list-sessions", "-F", "#{session_name}") == "work")
        }
    }

    @Test func commandForServers() {
        #expect(TerminalWindowController.withTmux(["ssh", "-p", "22", "web"]) == ["ssh", "-t", "-p", "22", "web", "exec sh -c 'exec \"${SHELL:-/bin/sh}\" -lc \"tmux -CC new-session -A -s mint\"'"])
    }
}
