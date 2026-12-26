import AppKit
import MintCore
import MintPlugins
import MintSpeech
@testable import MintUI
import Testing

/// Plugins in a real zsh.
@MainActor
struct PluginSessionTests {
    @MainActor private final class Plugins {
        let center: PluginCenter
        let commands = MintCommands()

        init(_ live: LiveSession, _ code: String, permissions: [String] = ["type"]) async throws {
            let store = SettingsStore(defaults: UserDefaults(suiteName: live.home.appendingPathComponent("plugin-settings").path)!)
            store.value.plugins["t"] = PluginSetting(enabled: true, granted: permissions)
            let folder = live.home.appendingPathComponent("Plugins/t")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: ["id": "t", "name": "T", "version": "1", "permissions": permissions]).write(to: folder.appendingPathComponent("plugin.json"))
            try Data(code.utf8).write(to: folder.appendingPathComponent("main.lua"))
            BuiltinCommands.register(in: commands)
            center = PluginCenter(manager: PluginManager(support: live.home, bundled: nil, settings: store), commands: commands, speaker: live.session.speaker, sounds: live.session.sounds)
            live.session.plugins = center
            live.session.isActive = true
            await center.manager.startEnabled()
            #expect(center.manager.entries.first?.problem == nil && center.manager.entries.first?.isLoaded == true)
        }

        func run(_ id: String, _ live: LiveSession) throws { live.window.run(try #require(commands.command(CommandID(rawValue: "plugin.t.\(id)")))) }
    }

    @Test func readersChangeOnlyWhatIsSaid() async throws {
        try await LiveSession.run { live in
            let plugins = try await Plugins(live, "mint.reader(function(l) if l == 'noise' then return false end return (l:gsub('long', 'short')) end)")
            try await live.wait("a reader") { plugins.center.manager.listens(to: "reader") }
            live.session.type("printf 'a long line\\nnoise\\nend\\n'")
            try await live.wait("the end") { live.said.contains("end") }
            #expect(live.said.contains("a short line") && !live.said.contains("noise") && !live.said.contains("a long line"))
            #expect(live.session.pluginOutput == ["a long line", "noise", "end"])
        }
    }

    @Test func runsCommandsAndGetsTheirResult() async throws {
        try await LiveSession.run { live in
            let plugins = try await Plugins(live, """
            mint.on('finish', function(c) mint.say('told ' .. c.command .. ' ' .. table.concat(c.output or {}, '+')) end)
            mint.command { id = 'go', title = 'Go', keys = { 'Ctrl+Shift+J', 'Cmd+T', 'j' }, run = function(ctx)
              local r = ctx.terminal:run('printf "1\\\\n2\\\\n"; (exit 3)', { wait = true })
              mint.say('got ' .. r.status .. ' ' .. table.concat(r.output, '+'))
              local bad, why = ctx.terminal:run('echo )', { wait = true })
              mint.say('bad ' .. tostring(bad) .. why:sub(1, 25))
              mint.say('typed ' .. tostring(ctx.terminal:type('echo x')))
              mint.sleep(0.3)
              local ok
              ok, why = ctx.terminal:run('ls')
              mint.say(tostring(ok) .. ' ' .. why .. ' ' .. ctx.terminal:input())
            end }
            """)
            try await live.wait("a command") { plugins.commands.command("plugin.t.go") != nil }
            #expect(plugins.commands.chords(for: "plugin.t.go", layer: .always).map(\.description) == ["Ctrl+Shift+J"])
            #expect(plugins.commands.command(for: KeyChord(parsing: "Cmd+T")!, reviewing: false)?.id != "plugin.t.go")
            try plugins.run("go", live)
            try await live.wait("the last answer") { live.said.contains("nil The command line is not empty echo x") }
            #expect(live.said.contains("got 3 1+2") && live.said.contains("bad nilThe command did not start") && live.said.contains("typed true"))
            // Its own commands are not told to it; the user's are.
            #expect(!live.said.contains { $0.hasPrefix("told") })
            live.session.type("")
            try await live.wait("the user's command") { live.said.contains("told echo x x") }
            #expect(live.session.pluginHistory.map(\.plugin) == ["t", nil])
            await plugins.center.manager.setEnabled("t", false)
            #expect(plugins.commands.command("plugin.t.go") == nil)
        }
    }

    @Test func answersProgramsButNotPasswords() async throws {
        try await LiveSession.run { live in
            let plugins = try await Plugins(live, """
            mint.on('line', function(l) if l.text:match('Go on') then mint.say('answer ' .. tostring(l.terminal:answer('yes'))) end end)
            mint.command { id = 'pass', title = 'P', run = function(ctx) local _, why = ctx.terminal:answer('secret') mint.say(why) _, why = ctx.terminal:type('secret') mint.say(why) end }
            """)
            try await live.wait("a command") { plugins.commands.command("plugin.t.pass") != nil }
            live.session.type("printf 'Go on? '; read a; echo \"was $a\"")
            try await live.wait("the answer") { live.said.contains("was yes") }
            live.session.type("read -s b")
            try await live.wait("the password") { live.session.runningCommand == "read -s b" }
            try await Task.sleep(for: .milliseconds(300))
            try plugins.run("pass", live)
            try await live.wait("refusals") { live.said.count { $0 == "A password is asked for" } == 2 }
        }
    }

    /// Closing the terminal must not leave a plugin waiting.
    @Test func closingEndsTheWait() async throws {
        try await LiveSession.run { live in
            let plugins = try await Plugins(live, """
            mint.command { id = 'go', title = 'Go', run = function(ctx) mint.say('waited ' .. tostring(ctx.terminal:run('sleep 30', { wait = true }))) end }
            """)
            try await live.wait("a command") { plugins.commands.command("plugin.t.go") != nil }
            try plugins.run("go", live)
            try await live.wait("the start") { live.session.runningCommand == "sleep 30" }
            live.session.close()
            try await live.wait("the end") { live.said.contains("waited nil") }
        }
    }

    @Test func bundledPluginKeysAreFree() throws {
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        #expect(commands.command(for: KeyChord(parsing: "Ctrl+Shift+G")!, reviewing: true) == nil)
        #expect(BuiltinCommands.menus.contains(PluginCenter.menu))
    }
}
