import AppKit
import MintCore
import MintReader
import MintSpeech
@testable import MintUI
import MintTerminal
import Testing

/// A whole session with a real zsh: from what a program prints to what is said.
@MainActor
final class LiveSession {
    /// Never shown.
    let window: TerminalWindowController
    var session: TerminalSession { window.session }
    private(set) var said: [String] = []
    private(set) var sounds: [String] = []
    let home: URL

    init(_ settings: MintSettings, profile: UUID? = nil) throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("mint-session-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try Data("PS1='> '\n".utf8).write(to: home.appendingPathComponent(".zshrc"))
        let speaker = Speaker(settings: settings), player = SoundPlayer()
        _ = NSApplication.shared
        let store = SettingsStore(defaults: UserDefaults(suiteName: home.appendingPathComponent("settings").path)!)
        store.value = settings
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        window = try TerminalWindowController(settings: store, commands: commands, speaker: speaker, sounds: player,
                                              launch: ShellLaunch(shell: "/bin/zsh", folder: home.path, version: "0", base: ["HOME": home.path, "PATH": "/usr/bin:/bin"]), version: "0", profile: profile)
        window.makeLaunch = { [home] in ShellLaunch(shell: "/bin/zsh", folder: $0 ?? home.path, version: "0", base: ["HOME": home.path, "PATH": "/usr/bin:/bin"]) }
        speaker.recorder = { [weak self] text, _ in self?.said.append(text) }
        player.recorder = { [weak self] in self?.sounds.append($0) }
        session.isActive = true
    }

    func wait(_ what: String, seconds: Double = 8, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else {
                Issue.record("Never \(what). Said: \(said)")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func close() {
        window.close()
        try? FileManager.default.removeItem(at: home)
    }

    static func run(_ settings: MintSettings = MintSettings(), profile: UUID? = nil, _ test: @MainActor (LiveSession) async throws -> Void) async throws {
        let live = try LiveSession(settings, profile: profile)
        defer { live.close() }
        try await live.wait("a prompt") { !live.said.isEmpty }
        try await test(live)
    }
}

@MainActor
struct SessionTests {
    @Test func triggersReplaceSilenceAndSound() async throws {
        var s = MintSettings(), a = Trigger(), b = Trigger()
        a.pattern = "build (\\w+)"
        a.isRegex = true
        a.speaks = "Result $1"
        a.sound = "Glass"
        b.pattern = "noise"
        b.silences = true
        s.triggers = [a, b]
        try await LiveSession.run(s) { live in
            live.session.type("printf 'one\\nbuild ok\\nnoise\\nend\\n'")
            try await live.wait("the end") { live.said.contains("end") }
            #expect(live.said.contains("Result ok") && live.said.contains("one"))
            #expect(!live.said.contains("noise") && !live.said.contains("build ok"))
            #expect(live.sounds.contains("Glass"))
        }
    }

    @Test func optionAsAltReachesKeyBindings() async throws {
        var s = MintSettings()
        s.optionAsAlt = .both
        try await LiveSession.run(s) { live in
            live.session.type("bindkey -s '^[e' 'echo al''tkey\\n'; echo bound")
            try await live.wait("the binding") { live.said.contains("bound") }
            // Option+E is a dead key in the U.S. layout. Which key types "e" depends on the layout.
            let events = (0..<50).compactMap { code in
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: 0, context: nil,
                                 characters: "", charactersIgnoringModifiers: "e", isARepeat: false, keyCode: code)
            }
            live.window.terminal.keyDown(with: try #require(events.first { $0.characters(byApplyingModifiers: []) == "e" }))
            try await live.wait("the bound command") { live.said.contains("altkey") }
        }
    }

    @Test func triggersWorkWhileOutputIsNotRead() async throws {
        var s = MintSettings(), a = Trigger()
        a.pattern = "needle"
        a.speaks = "Found"
        s.triggers = [a]
        s.speaksOutput = false
        let live = try LiveSession(s)
        defer { live.close() }
        try await Task.sleep(for: .milliseconds(700))
        live.session.type("printf 'hay\\nneedle\\n'; false")
        try await live.wait("the status") { live.said.contains("Exit status 1") }
        #expect(live.said.contains("Found") && !live.said.contains("hay"))
    }

    @Test func watchesAndHistory() async throws {
        try await LiveSession.run { live in
            #expect(live.session.watchEnd() == "No command is running")
            #expect(live.session.watchText("three").hasPrefix("You will"))
            live.session.isActive = false
            live.session.type("sleep 0.5; echo three; false")
            try await live.wait("running") { live.session.statusText.contains("is running") }
            #expect(live.session.watchEnd() == "You will be told when it ends")
            try await live.wait("the end") { live.said.contains { $0.hasSuffix("ended, exit status 1") } }
            try await live.wait("the text") { live.said.contains("three") }
            #expect(live.session.history.map(\.status) == [1])
            #expect(live.session.review.moveToCommand(fromEnd: 1).contains("echo three"))
        }
    }

    @Test func actionKeyGoesToFoldersAndOpensFiles() async throws {
        var opened: [URL] = [], shown: [URL] = []
        LinkOpener.opener = { opened.append($0); return true }
        LinkOpener.revealer = { shown.append($0) }
        try await LiveSession.run { live in
            let session = live.session, window = live.window
            /// The review cursor on the last place with this text.
            @MainActor func find(_ text: String) {
                session.review.reset()
                #expect(session.review.search(text, -1) != "Not found")
            }
            session.type("mkdir -p 'My Files/inner'; cd 'My Files'; touch a.txt go.command; clear")
            try await live.wait("the files") { session.history.count == 1 && session.localFolder?.hasSuffix("/My Files") == true }
            session.type("ls")
            try await live.wait("the list") { session.history.count == 2 }
            // The names stay those of the folder that was listed.
            session.type("cd /")
            try await live.wait("the move") { session.history.count == 3 && session.localFolder == "/" }
            find("a.txt")
            window.act()
            #expect(live.said.last == "Opening" && opened.map(\.lastPathComponent) == ["a.txt"])
            find("go.command")
            window.act()
            #expect(live.said.last?.hasPrefix("This would run") == true && shown.map(\.lastPathComponent) == ["go.command"])
            #expect(opened.count == 1)
            find("inner")
            window.act()
            #expect(live.said.last == "Going to inner")
            try await live.wait("the folder") { session.localFolder?.hasSuffix("/My Files/inner") == true }
            // What is typed already must not run with it.
            _ = session.insertText("echo half")
            try await live.wait("the text") { session.engine.snapshot().rows.contains { $0.trimmedText == "> echo half" } }
            #expect(session.run("cd /") == "The command line is not empty")
            #expect(session.insertText("a\nb")?.contains("control characters") == true)
        }
    }

    @Test func actionKeyIsRefusedWhileAProgramRuns() async throws {
        try await LiveSession.run { live in
            live.session.type("cat")
            try await live.wait("cat") { live.session.foregroundProgram == "cat" }
            #expect(live.session.run("cd /") == "cat is running")
        }
    }

    @Test func editorCommands() {
        #expect(Editors.command("vim +{line} {file}", file: "/a b/x.c", line: 12) == "vim +12 /a\\ b/x.c")
        #expect(Editors.command("nano", file: "/x", line: nil) == "nano /x")
        var s = MintSettings()
        s.editor = Editors.inTerminal
        s.editorCommand = "vim +{line} {file}"
        let titles = TargetActions.fitting(.file(path: "/etc/hosts", line: 3), s).map(\.title)
        #expect(titles.first == "Open Line 3 in vim" && titles.contains("Open"))
        s.editor = ""
        #expect(TargetActions.fitting(.file(path: "/etc/hosts", line: 3), s).first?.title == "Open")
        #expect(TargetActions.fitting(.folder("/etc"), s).first?.title == "Go There")
    }

    @Test func colouredLinesHaveAnotherPitchAndKindsOfSpeechTheirRole() async throws {
        var s = MintSettings()
        s.colorPitch = .problems
        try await LiveSession.run(s) { live in
            var items: [SpeechItem] = []
            live.session.speaker.itemRecorder = { items.append($0) }
            live.session.type("printf '\\e[31mbad\\e[0m\\nplain\\n\\e[32mgood\\e[0m\\n'; false")
            try await live.wait("the status") { live.said.contains("Exit status 1") }
            func item(_ text: String) -> SpeechItem? { items.last { $0.text == text } }
            #expect(item("bad") == SpeechItem("bad", .output, pitch: 1.3) && item("plain") == SpeechItem("plain", .output) && item("good")?.pitch == 1)
            #expect(item("Exit status 1")?.role == .message)
            try await live.wait("the prompt") { items.contains { $0.role == .prompt } }
            live.window.answer("a line")
            #expect(items.last == SpeechItem("a line", .keys))
        }
    }

    @Test func codeReadingIsSwitchedWithItsKey() async throws {
        try await LiveSession.run(MintSettings()) { live in
            #expect(live.session.toggleCodeReading() == "Code reading on")
            live.session.type("clear; printf 'x:\\n  y\\n  z;\\nend\\n'")
            try await live.wait("the end") { live.said.contains("no indent, end") }
            #expect(live.said.contains("x colon") && live.said.contains("indent 2, y") && live.said.contains("z semi"), "\(live.said)")
            #expect(live.session.toggleCodeReading() == "Code reading off")
        }
    }

    @Test func serversOpenInATab() async throws {
        let live = try LiveSession(MintSettings())
        defer { live.close() }
        var opened: [String?] = []
        live.window.openWindow = { _, _, command in opened.append(command) }
        live.window.connect("me@web:2222")
        live.window.connect("-oProxyCommand=evil")
        #expect(opened == ["ssh -p 2222 me@web"])
        #expect(live.said.last == "That is not a server's name")
    }

    @Test func triggersMarkLines() async throws {
        var s = MintSettings(), t = Trigger()
        t.pattern = "error"
        t.marks = true
        s.triggers = [t]
        try await LiveSession.run(s) { live in
            live.session.type("clear; printf 'one\\nan err''or here\\nthree\\nerr''or two\\nend\\n'")
            try await live.wait("the end") { live.said.contains("end") }
            #expect(live.said.contains("an error here"))
            #expect(live.session.review.moveMark(-1) == "error two")
            #expect(live.session.review.moveMark(-1) == "an error here")
            #expect(live.session.review.moveMark(-1) == "No earlier mark")
        }
    }

    @Test func scriptsRunAtTheFirstPrompt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mint script \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("it's.command")
        try Data("#!/bin/sh\necho ran\nexit 3\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let live = try LiveSession(MintSettings())
        defer { live.close() }
        live.window.runAtStart(script: script.path)
        // The shell stays, and says how it went.
        try await live.wait("the status") { live.said.contains("ran") && live.said.contains("Exit status 3") }
        #expect(live.session.history.count == 1 && !live.session.hasEnded)
    }

    @Test func progressIsToldInSteps() async throws {
        try await LiveSession.run { live in
            // Each number stays until it was read, however busy the Mac is.
            live.session.type("for i in 1 5 12 18 25 31; do printf '\\r%d%%' $i; until [ -e read$i ]; do sleep 0.02; done; done; echo; printf '\\e]9;4;1;70\\e\\\\'; echo end")
            for i in [1, 5, 12, 18, 25, 31] {
                try await live.wait("\(i)%") { live.session.reader.line.text.hasPrefix("\(i)%") }
                try Data().write(to: live.home.appendingPathComponent("read\(i)"))
            }
            try await live.wait("the end") { live.said.contains("end") }
            // The first number is said only while it still counts as the answer to Return.
            #expect(live.said.filter { $0.hasSuffix(" percent") && $0 != "1 percent" } == ["12 percent", "25 percent", "31 percent", "70 percent"])
        }
    }

    @Test func spinnersSayWorkingOnceAndBarsTheirSteps() async throws {
        try await LiveSession.run { live in
            // Like npm: a spinner without words, then the result over it, and the spinner again.
            live.session.type("for i in 1 2 3; do for c in \u{280B} \u{2819} \u{2839}; do printf '\\e[1G\\e[0K%s' $c; sleep 0.05; done; done; printf '\\e[1G\\e[0Kadded 5\\n\u{2819}'; sleep 0.2; printf '\\e[1G\\e[0K'; echo end")
            try await live.wait("the end") { live.said.contains("end") }
            #expect(live.said.filter { $0 != "greater" } == ["Working", "added 5", "end"])
            // Like curl: a bar of growing length, told each ten percent.
            let start = live.said.count
            live.session.type("for i in 5 14 17 25 29 100; do printf '\\r%s %d.0%%' ${(l:i::#:)} $i; until [ -e bar$i ]; do sleep 0.02; done; done; echo; echo over")
            for i in [5, 14, 17, 25, 29, 100] {
                try await live.wait("\(i)%") { live.session.reader.line.text.contains(" \(i).0%") }
                try Data().write(to: live.home.appendingPathComponent("bar\(i)"))
            }
            try await live.wait("the end of the bar") { live.said.contains("over") }
            #expect(live.said[start...].filter { $0 != "greater" } == ["14 percent", "25 percent", "100 percent", "over"])
        }
    }

    @Test func tabsSayTheirTitle() async throws {
        try await LiveSession.run { first in
            #expect(first.window.tabName == "Tab 1 of 1")
            first.session.type("printf '\\e]2;Notes - vim\\a'; echo titled")
            try await first.wait("the title") { first.said.contains("titled") }
            #expect(first.window.tabName.hasPrefix("Notes"))
            first.window.goToTab(1)
            first.window.isQuick = true
            #expect(first.window.window?.title.hasPrefix("Quick Terminal, Notes") == true)
            first.window.isQuick = false
            #expect(first.said.last?.hasPrefix("Notes") == true)
            first.window.goToTab(4)
            #expect(first.said.last == "No tab 4")

            // Changing tabs, however it was done; another window says nothing.
            let second = try LiveSession(MintSettings())
            defer { second.close() }
            let change = Notification(name: NSWindow.didBecomeKeyNotification)
            first.window.windowDidBecomeKey(change)
            second.window.windowDidBecomeKey(change)
            #expect(!second.said.contains { $0.hasPrefix("Tab ") })
            try #require(first.window.window).addTabbedWindow(try #require(second.window.window), ordered: .above)
            let said = first.said.count
            first.window.windowDidBecomeKey(change)
            #expect(first.said[said...].contains { $0.hasPrefix("Notes") })
            second.window.windowDidBecomeKey(change)
            #expect(second.said.contains("Tab 2 of 2"))
        }
    }

    @Test func tabsMoveLeftAndRight() async throws {
        try await LiveSession.run { first in
            first.window.moveTab(by: 1)
            #expect(first.said.last == "Only one tab")
            let second = try LiveSession(MintSettings()), third = try LiveSession(MintSettings())
            defer { second.close(); third.close() }
            let a = try #require(first.window.window), b = try #require(second.window.window), c = try #require(third.window.window)
            a.addTabbedWindow(b, ordered: .above)
            b.addTabbedWindow(c, ordered: .above)
            let group = try #require(a.tabGroup)
            #expect(group.windows == [a, b, c])
            group.selectedWindow = a
            for (delta, order, said) in [(-1, [a, b, c], "Start"), (1, [b, a, c], "Tab 2 of 3"), (1, [b, c, a], "Tab 3 of 3"), (1, [b, c, a], "End"), (-1, [b, a, c], "Tab 2 of 3")] {
                first.window.moveTab(by: delta)
                #expect(group.windows == order && group.selectedWindow === a && first.said.last == said)
            }
        }
    }

    @Test func otherTabsAndLongCommandsAreToldElsewhere() async throws {
        var s = MintSettings()
        s.longCommand = 0.3
        s.feedback["otherTab"] = Feedback(sound: "Pop")
        try await LiveSession.run(s) { live in
            live.session.isActive = false
            live.session.type("echo a; sleep 0.5; echo b")
            try await live.wait("the end") { live.said.contains { $0.contains("ended, exit status 0, after") } }
            #expect(live.sounds.filter { $0 == "Pop" }.count == 1)
            #expect(!live.said.contains("a"))
        }
    }

    @Test func zshCompletionsAreInserted() async throws {
        try await LiveSession.run { live in
            live.session.type("autoload -Uz compinit; compinit -u; touch 'alpha one' alphatwo; print ready")
            try await live.wait("files") { live.said.contains("ready") }
            try await Task.sleep(for: .milliseconds(500))
            for letter in "ls al" { live.session.send(TerminalKey(code: .init(rawValue: 0), text: String(letter)), kind: .character) }
            let tab = TerminalKey(code: TerminalKey.code(macKeyCode: 0x30))
            live.session.send(tab, kind: .tab)
            try await Task.sleep(for: .milliseconds(200))
            live.session.send(tab, kind: .tab)
            try await live.wait("the list") { live.said.contains { $0.contains("1 of 2") } }
            #expect(live.session.completionKey(KeyChord(.down)))
            try await live.wait("the second") { live.said.contains { $0.contains("alphatwo, 2 of 2") } }
            #expect(live.session.completionKey(KeyChord(.enter)))
            try await live.wait("the command") { live.session.engine.snapshot().rows.contains { $0.trimmedText == "> ls alphatwo" } }
        }
    }

    @Test func typingInAPickerReadsTheNewChoice() async throws {
        try await LiveSession.run { live in
            // Like fzf: a line to type in, and a list above it with the chosen item in colour.
            let script = """
            draw() { printf '\\e[H\\e[J%s\\r\\n> %s' "$2" "$1"; }
            printf '\\e[?1049h'; draw '' $'\\e[44mapple\\e[0m'
            read -sk1; draw b $'\\e[44mbanana\\e[0m'
            read -sk1; draw ba $'\\e[44mbanana\\e[0m'
            read -sk1; draw bax ''
            read -sk1; printf '\\e[?1049l'
            """
            try Data(script.utf8).write(to: live.home.appendingPathComponent("pick"))
            live.session.type("zsh -f pick")
            try await live.wait("the list") { live.said.contains("apple") }
            @MainActor func key(_ text: String) { live.session.send(TerminalKey(code: .init(rawValue: 0), text: text), kind: .character) }
            key("b")
            try await live.wait("the new choice") { live.said.suffix(2) == ["b", "banana"] }
            key("a")
            try await live.wait("the letter") { live.said.last == "a" }
            try await Task.sleep(for: .milliseconds(700))
            #expect(live.said.last == "a")
            key("x")
            try await live.wait("nothing left") { live.said.suffix(2) == ["x", "No match"] }
        }
    }

    @Test func vimLessAndManByTheirCursor() async throws {
        try await LiveSession.run { live in
            @MainActor func press(_ code: UInt16, _ kind: KeyKind) { live.session.send(TerminalKey(code: TerminalKey.code(macKeyCode: code)), kind: kind) }
            @MainActor func key(_ text: String) { live.session.send(TerminalKey(code: .init(rawValue: 0), text: text), kind: .character) }
            live.session.type("printf 'first line\\nsecond line\\nthird\\n' > t.txt; vim -u NONE t.txt")
            try await live.wait("vim") { live.said.contains("first line") && live.session.engine.isAlternateScreen }
            try await Task.sleep(for: .milliseconds(300))
            press(0x7D, .down)
            try await live.wait("the next line") { live.said.last == "second line" }
            press(0x7C, .right)
            try await live.wait("the next character") { live.said.last == "e" }
            key("j")
            try await live.wait("vim's own key") { live.said.last == "third" }
            key(":"); key("q"); press(0x24, .enter)
            try await live.wait("the shell") { !live.session.engine.isAlternateScreen }
            live.session.type("seq 1 200 | less")
            try await live.wait("less") { live.session.engine.isAlternateScreen && live.said.contains("20") }
            key(" ")
            try await live.wait("the next page") { live.said.contains("40") }
            key("q")
            try await live.wait("the shell") { !live.session.engine.isAlternateScreen }
        }
    }
}
