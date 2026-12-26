import Foundation
import MintCore
@testable import MintPlugins
import Testing

@MainActor
final class FakeTerminal: PluginTerminal {
    var typed: [String] = []
    var pluginInfo = PluginTerminalInfo(folder: "/private/tmp", title: "T", program: "zsh", command: nil, isOnServer: false)
    var pluginScreen = ["one", "two"]
    var pluginOutput = ["two"]
    var pluginLine = "one"
    var pluginInput = "ls"
    var pluginHistory = [PluginCommandRun(command: "ls", status: 0, seconds: 1, folder: nil)]
    var problem: String?
    func pluginType(_ text: String) -> String? { typed.append("type " + text); return problem }
    func pluginAnswer(_ text: String) -> String? { typed.append("answer " + text); return problem }
    func pluginRun(_ command: String, by id: String, ended: (@MainActor (PluginCommandRun?) -> Void)?) -> String? {
        typed.append("run " + command)
        if problem == nil { ended?(PluginCommandRun(command: command, status: 3, seconds: 0, folder: nil, plugin: id, output: ["out"])) }
        return problem
    }
}

@MainActor
final class FakeHost: PluginHost {
    let terminal = FakeTerminal()
    var frontTerminal: Int? = 1
    func terminal(_ id: Int) -> (any PluginTerminal)? { id == 1 ? terminal : nil }
    var said: [String] = []
    var asked: [PluginDialog] = []
    var answers: [PluginDialogAnswer] = []
    var commands: [PluginCommand] = []
    var clipboardText: String?
    func say(_ text: String, interrupting: Bool) { said.append(text) }
    func play(sound: String) {}
    func notify(_ title: String, _ text: String) {}
    func ask(_ dialog: PluginDialog, terminal: Int?) async -> PluginDialogAnswer {
        asked.append(dialog)
        return answers.isEmpty ? .confirmed : answers.removeFirst()
    }
    func register(_ command: PluginCommand) -> [String] { commands.append(command); return [] }
    func unregister(_ ids: [String]) { commands.removeAll { ids.contains($0.id) } }
    func listeningChanged() {}
}

/// A Plugins folder with one plugin, removed afterwards.
@MainActor
final class Setup {
    let root: URL
    let settings: SettingsStore
    let manager: PluginManager
    let host = FakeHost()

    init(_ code: String = "", permissions: [String] = [], files: [String: String] = [:], bundled: URL? = nil) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("mint-plugins-\(UUID().uuidString)")
        settings = SettingsStore(defaults: UserDefaults(suiteName: root.path + "-settings")!)
        manager = PluginManager(support: root, bundled: bundled, settings: settings)
        manager.host = host
        guard !code.isEmpty else { return }
        try add("t", code, permissions: permissions, files: files)
    }

    func add(_ id: String, _ code: String, permissions: [String] = [], files: [String: String] = [:]) throws {
        let folder = manager.folder.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["id": id, "name": "Plugin \(id)", "version": "1", "permissions": permissions]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("plugin.json"))
        for (name, text) in files.merging(["main.lua": code], uniquingKeysWith: { $1 }) { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
        manager.scan()
    }

    isolated deinit {
        manager.stopAll()
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(atPath: root.path + "-settings.plist")
    }

    /// Turns the plugin on and waits for what it says.
    func said(_ count: Int = 1) async throws -> [String] {
        await manager.setEnabled("t", true)
        try await wait { host.said.count >= count }
        return host.said
    }

    func wait(_ done: () -> Bool) async throws {
        for _ in 0..<250 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Said: \(host.said), log: \(manager.entries.map(\.log)), problems: \(manager.entries.map(\.problem))")
    }

    func line(_ text: String) -> PluginLine { PluginLine(text: text, kind: "output", command: nil, program: "zsh") }
}

@MainActor
struct PluginTests {
    @Test func offUntilTurnedOnAndAskedOnce() async throws {
        let s = try Setup("mint.say('on')", permissions: ["shell", "type"])
        await s.manager.startEnabled()
        #expect(!s.manager.entries[0].isLoaded && s.host.asked.isEmpty)
        s.host.answers = [.cancelled]
        await s.manager.setEnabled("t", true)
        #expect(!s.manager.entries[0].isEnabled)
        #expect(try await s.said() == ["on"])
        #expect(s.host.asked == [.permissions(plugin: "Plugin t", permissions: [.type, .shell]), .permissions(plugin: "Plugin t", permissions: [.type, .shell])])
        await s.manager.setEnabled("t", false)
        #expect(!s.manager.entries[0].isLoaded)
        await s.manager.setEnabled("t", true)
        #expect(s.host.asked.count == 2)
    }

    @Test func permissionsAreNeeded() async throws {
        let s = try Setup("""
        for _, f in ipairs({ function() mint.shell('true') end, function() mint.http('http://127.0.0.1') end, function() mint.terminal():run('ls') end,
                             function() mint.terminal():type('ls') end, function() mint.terminal():answer('y') end }) do
          local ok, message = pcall(f)
          mint.say(tostring(ok) .. ' ' .. message:match('needs the (%a+)'))
        end
        """)
        #expect(try await s.said(5) == ["false shell", "false network", "false type", "false type", "false type"])
        #expect(s.host.terminal.typed.isEmpty)
    }

    /// Asked for later, a permission is not simply there.
    @Test func newPermissionsAreAskedFor() async throws {
        let s = try Setup("mint.say('1')")
        _ = try await s.said()
        try s.add("t", "mint.say(tostring(pcall(mint.shell, 'true')))", permissions: ["shell"])
        await s.manager.reload("t")
        try await s.wait { s.host.said.count == 2 }
        #expect(s.host.said[1] == "false")
    }

    @Test func sandbox() async throws {
        let s = try Setup("""
        local found = {}
        for _, name in ipairs({ 'io', 'debug', 'dofile', 'loadfile', 'package', 'ffi', 'jit', 'raw' }) do if _G[name] then found[#found + 1] = name end end
        if os.execute or os.remove or os.getenv then found[#found + 1] = 'os' end
        if loadstring(string.dump(function() end)) then found[#found + 1] = 'binary' end
        for _, name in ipairs({ 'ffi', 'jit', '../t/main', 'other' }) do if pcall(require, name) then found[#found + 1] = 'require ' .. name end end
        mint.say('found ' .. table.concat(found, ',') .. require('part'))
        """, files: ["part.lua": "return ' part'"])
        try FileManager.default.createSymbolicLink(at: s.manager.folder.appendingPathComponent("t/other.lua"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        #expect(try await s.said() == ["found  part"])
    }

    @Test func terminalAndTyping() async throws {
        let s = try Setup("""
        local t = mint.terminal()
        mint.say(table.concat({ t:info().folder, t:screen()[2], t:output()[1], t:line(), t:input(), t:history()[1].command }, ' '))
        local r = t:run('make', { wait = true })
        mint.say(r.status .. r.output[1])
        mint.say(tostring(t:run('a')) .. tostring(t:type('b')) .. tostring(t:answer('c')))
        """, permissions: ["type"])
        #expect(try await s.said(3) == ["/private/tmp two two one ls ls", "3out", "truetruetrue"])
        #expect(s.host.terminal.typed == ["run make", "run a", "type b", "answer c"])
        s.host.terminal.problem = "busy"
        try s.add("u", "for _, o in ipairs({ {}, { wait = true } }) do local ok, why = mint.terminal():run('x', o) mint.say(tostring(ok) .. why) end", permissions: ["type"])
        await s.manager.setEnabled("u", true)
        try await s.wait { s.host.said.count == 5 }
        #expect(s.host.said.suffix(2) == ["nilbusy", "nilbusy"])
    }

    @Test func readers() async throws {
        let s = try Setup("""
        mint.reader(function(line, info)
          if line == 'quiet' then return false end
          if line == 'bad' then error('oops') end
          if line == 'same' then return end
          return line:upper() .. info.program
        end)
        mint.say('ready')
        """)
        _ = try await s.said()
        #expect(s.manager.read(["quiet", "same", "bad", "a"].map(s.line)) == [nil, "same", "bad", "Azsh"])
        try await s.wait { s.host.said.count == 2 }
        #expect(s.host.said[1].contains("oops"))
    }

    /// A plugin that hangs holds up the speech three times shortly, and never the app.
    @Test func hangingReadersAreStopped() async throws {
        let s = try Setup("mint.reader(function() while true do pcall(function() while true do end end) end end) mint.say('ready')")
        _ = try await s.said()
        let start = Date()
        for _ in 0..<4 { #expect(s.manager.read([s.line("a")]) == ["a"]) }
        #expect(Date().timeIntervalSince(start) < 1.5)
        #expect(!s.manager.entries[0].isLoaded && s.manager.entries[0].problem != nil && s.host.said.contains { $0.contains("too slow") })
        // Its thread is free again: a new one starts and works.
        try s.add("t", "mint.say('again')")
        await s.manager.reload("t")
        try await s.wait { s.host.said.last == "again" }
    }

    @Test func eventsWaitAndSkipTheRunner() async throws {
        let s = try Setup("""
        mint.on('line', function(line) mint.sleep(0.01) mint.say(line.text) end)
        mint.on('finish', function(c) mint.say(c.command .. c.status .. #c.output .. tostring(c.plugin) .. c.terminal:line()) end)
        mint.say('ready')
        """)
        _ = try await s.said()
        s.manager.send(.lines(["a", "b"]), terminal: 1, runner: nil)
        try await s.wait { s.host.said.count == 3 }
        s.manager.send(.lines(["own"]), terminal: 1, runner: "t")
        s.manager.send(.finish(PluginCommandRun(command: "x", status: 1, seconds: 0, folder: nil, plugin: "u", output: ["1", "2"])), terminal: 1, runner: "u")
        try await s.wait { s.host.said.count == 4 }
        #expect(s.host.said == ["ready", "a", "b", "x12uone"])
    }

    @Test func commandsComeAndGo() async throws {
        let s = try Setup("mint.command { id = 'c', title = 'C', keys = { 'Ctrl+Shift+J' }, run = function(ctx) mint.say(mint.choose('Which', { 'a', 'b' }) .. ctx.terminal:line()) end }")
        await s.manager.setEnabled("t", true)
        let command = try #require(s.host.commands.first)
        #expect(command.id == "plugin.t.c" && command.keys == ["Ctrl+Shift+J"])
        s.host.answers = [.chosen(1)]
        command.run(1)
        try await s.wait { !s.host.said.isEmpty }
        #expect(s.host.said == ["2one"])
        await s.manager.setEnabled("t", false)
        #expect(s.host.commands.isEmpty)
    }

    @Test func shellStoreAndJSON() async throws {
        let s = try Setup("""
        local r = mint.shell('pwd; cat; exit 4', { input = 'in' })
        mint.say(r.status .. r.output)
        mint.shell('true', { input = string.rep('x', 1000000) })
        mint.store.set('n', { 1, 2 })
        mint.say(mint.json.encode(mint.store.get('n')) .. mint.json.decode('{"a":"b"}').a)
        """, permissions: ["shell"])
        #expect(try await s.said(2) == ["4/private/tmp\nin", "[1,2]b"])
    }

    @Test func http() async throws {
        // A server of one answer, with what macOS has.
        let server = Process(), out = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        server.arguments = ["-MIO::Socket::INET", "-e", """
        $|=1; my $s = IO::Socket::INET->new(LocalAddr => '127.0.0.1', Listen => 1) or die; print $s->sockport, "\\n"; my $c = $s->accept; my $r = '';
        while (<$c>) { $r .= $_ if /^(POST|X-T)/; last if /^\\r$/ } $r =~ s/\\r?\\n/|/g; read($c, my $b, 4);
        print $c "HTTP/1.1 201 Created\\r\\nX-A: 1\\r\\nConnection: close\\r\\nContent-Length: " . length("$r$b") . "\\r\\n\\r\\n$r$b";
        """]
        server.standardOutput = out
        try server.run()
        defer { server.terminate() }
        let port = String(data: out.fileHandleForReading.availableData, encoding: .utf8)!.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = try Setup("""
        local r = mint.http { url = 'http://127.0.0.1:\(port)/p', method = 'post', headers = { ['X-T'] = 'v' }, body = 'body' }
        mint.say(r.status .. r.headers['x-a'] .. r.body)
        mint.say(tostring(pcall(mint.http, 'file:///etc/hosts')))
        """, permissions: ["network"])
        let said = try await s.said(2)
        #expect(said[0].hasPrefix("2011POST /p") && said[0].contains("X-T: v") && said[0].hasSuffix("body") && said[1] == "false")
    }

    @Test func errorsAreTold() async throws {
        let s = try Setup("local x = nil\nx()")
        await s.manager.setEnabled("t", true)
        #expect(s.manager.entries[0].problem?.contains("main.lua:2") == true && s.manager.entries[0].isEnabled && !s.manager.entries[0].isLoaded)
    }

    // MARK: The plugins that Mint comes with

    static let bundled = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Plugins").standardizedFileURL

    @Test func ownCopiesTakeThePlaceOfBundledOnes() throws {
        let s = try Setup(bundled: Self.bundled)
        s.manager.scan()
        #expect(s.manager.entries.count == 3 && s.manager.entries.allSatisfy { $0.isBundled && $0.problem == nil && !$0.isEnabled })
        try s.add("com.flameborn.test-summary", "mint.say('mine')")
        #expect(s.manager.entries.count == 3 && s.manager.entries.count { $0.isBundled } == 2)
    }

    @Test func shortLogLines() async throws {
        let s = try Setup(bundled: Self.bundled)
        s.manager.scan()
        await s.manager.setEnabled("com.flameborn.short-log-lines", true)
        try await s.wait { s.manager.listens(to: "reader") }
        let long = String(repeating: "a", count: 299) + "\u{e9}" + String(repeating: "b", count: 50)
        let read = s.manager.read(["2026-12-26 10:15:00.123 Started", "2026-12-26T10:15:00+01:00 Up", "[10:15:00] x", "Dec 26 10:15:00 host sshd", "2026-12-26 10:15:00", "plain", long].map(s.line))
        #expect(read.prefix(6) == ["Started", "Up", "x", "host sshd", "2026-12-26 10:15:00", "plain"])
        #expect(read[6] == String(repeating: "a", count: 299) + ", and 52 more characters")
    }

    @Test func gitInWords() async throws {
        let s = try Setup(bundled: Self.bundled)
        s.manager.scan()
        await s.manager.setEnabled("com.flameborn.git-in-words", true)
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/bin/sh")
        git.arguments = ["-c", "mkdir r && cd r && git init -q -b main && touch a b && git add a"]
        git.currentDirectoryURL = s.root
        try git.run()
        git.waitUntilExit()
        s.host.terminal.pluginInfo.folder = s.root.appendingPathComponent("r").path
        let command = try #require(s.host.commands.first)
        command.run(1)
        try await s.wait { s.host.said.count == 1 }
        s.host.terminal.pluginInfo.folder = "/"
        command.run(1)
        try await s.wait { s.host.said.count == 2 }
        #expect(s.host.said == ["main, 1 staged, 1 new", "This is not a git repository"])
    }

    @Test func testSummary() async throws {
        let s = try Setup(bundled: Self.bundled)
        s.manager.scan()
        await s.manager.setEnabled("com.flameborn.test-summary", true)
        try await s.wait { s.manager.listens(to: "finish") }
        let outputs = [
            ["FAILED tests/a.py::test_x - assert", "=== 2 failed, 10 passed in 1.20s ==="],
            ["test b ... FAILED", "test result: FAILED. 3 passed; 1 failed; 0 ignored", "test result: ok. 4 passed; 0 failed; 0 ignored"],
            ["Tests:       5 passed, 5 total"],
            [" Tests  1 failed | 5 passed (6)"],
            ["--- PASS: TestA (0.00s)", "--- FAIL: TestB (0.00s)", "FAIL"],
            ["x Test run with 41 tests in 5 suites passed after 3.1 seconds."],
            ["x Test readers() failed after 0.1 seconds with 1 issue.", "x Test b() failed after 0.1 seconds with 2 issues.", "x Suite S failed after 1 seconds with 3 issues.", "x Test run with 41 tests in 5 suites failed after 3.1 seconds with 3 issues."],
        ]
        for output in outputs {
            let count = s.host.said.count
            s.manager.send(.finish(PluginCommandRun(command: "t", status: 1, seconds: 1, folder: nil, output: output)), terminal: 1, runner: nil)
            try await s.wait { s.host.said.count == count + 1 }
        }
        s.manager.send(.finish(PluginCommandRun(command: "ls", status: 0, seconds: 1, folder: nil, output: ["12 passed the door"])), terminal: 1, runner: nil)
        try await Task.sleep(for: .milliseconds(100))
        #expect(s.host.said == ["Tests failed: 2, passed: 10. The first is tests/a.py::test_x", "Tests failed: 1, passed: 7. The first is b", "All 5 tests passed",
                                "Tests failed: 1, passed: 5", "Tests failed: 1, passed: 1. The first is TestB", "All 41 tests passed", "Tests failed: 2, passed: 39. The first is readers()"])
    }
}
