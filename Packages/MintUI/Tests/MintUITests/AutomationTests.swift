import Foundation
import MintCore
import MintPlugins
import MintSpeech
@testable import MintUI
import Testing

@MainActor @Suite(.serialized)
struct AutomationTests {
    /// A window opened by automation is a second session.
    private func run(_ test: @MainActor (LiveSession, Automation, @escaping () -> [Automation.NewTerminal]) async throws -> Void) async throws {
        var s = MintSettings()
        var work = Profile()
        work.name = "Work"
        s.profiles = [work]
        try await LiveSession.run(s) { live in
            let store = SettingsStore(defaults: UserDefaults(suiteName: live.home.appendingPathComponent("automation").path)!)
            store.value = s
            let commands = MintCommands()
            BuiltinCommands.register(in: commands)
            let center = PluginCenter(manager: PluginManager(support: live.home, bundled: nil, settings: store), commands: commands, speaker: live.session.speaker, sounds: SoundPlayer())
            live.session.plugins = center
            var opened: [LiveSession] = [], asked: [Automation.NewTerminal] = []
            defer { opened.forEach { $0.close() } }
            let mint = Automation(center: center, commands: commands, settings: store, openTerminal: { new in
                asked.append(new)
                guard let other = try? LiveSession(s) else { return nil }
                other.session.plugins = center
                opened.append(other)
                return other.window
            }, runInApp: { _ in })
            try await test(live, mint) { asked }
        }
    }

    private func problem(_ run: () async throws -> Void) async -> String {
        do { try await run() } catch { return error.localizedDescription }
        return ""
    }

    @Test func commandsAndTheirResults() async throws {
        try await run { live, mint, _ in
            let id = try #require(mint.front)
            let result = try await mint.runAndWait("printf 'one\\ntwo\\n'; false", in: nil)
            #expect(result.output == "one\ntwo" && result.status == 1)
            #expect(try mint.detail(.output, of: id) == "one\ntwo" && mint.detail(.status, of: id) == "1" && mint.detail(.command, of: id).hasSuffix("false"))
            #expect(try mint.detail(.program, of: id) == "zsh")
            // Nothing runs with it, before it or after it.
            #expect(await problem { try mint.run("echo a\necho b", in: id) }.contains("one line"))
            #expect(await problem { try mint.run(" ", in: id) } == "There is no command")
            #expect(await problem { try mint.run("true", in: 999_999) } == "That terminal is closed")
            try mint.type("echo half", in: id, submits: false)
            try await live.wait("the text") { live.session.pluginInput == "echo half" }
            #expect(await problem { _ = try await mint.runAndWait("true", in: id) } == "The command line is not empty")
        }
    }

    @Test func answersButNoPasswords() async throws {
        try await run { live, mint, _ in
            try mint.run("read x; echo got $x; stty -echo; read y; stty echo; echo end", in: nil)
            try await live.wait("the command") { live.session.runningCommand != nil }
            #expect(await problem { try mint.run("true", in: nil) } != "")
            try mint.type("yes", in: nil, submits: true)
            try await live.wait("the answer") { live.said.contains("got yes") }
            try await live.wait("the password prompt") { live.session.isReadingPassword }
            #expect(await problem { try mint.type("secret", in: nil, submits: true) } == "A password is asked for")
            #expect(await problem { try mint.type("secret", in: nil, submits: false) } == "A password is asked for")
            live.session.type("")
            try await live.wait("the end") { live.said.contains("end") }
        }
    }

    @Test func newTerminals() async throws {
        try await run { _, mint, asked in
            let result = try await mint.runAndWait("echo new", in: Automation.NewTerminal(command: "ignored"))
            #expect(result.output == "new" && result.status == 0)
            #expect(asked().first?.staysEmpty == true && asked().first?.command == nil)
            #expect(mint.sessions.count == 2)
            #expect(await problem { try mint.open(Automation.NewTerminal(folder: "/no such folder")) } == "There is no folder /no such folder")
            #expect(await problem { try mint.open(Automation.NewTerminal(command: "a\u{1b}b")) }.contains("one line"))
            #expect(try mint.profile(named: "work") == mint.profiles[0].id)
            #expect(await problem { _ = try mint.profile(named: "Play") } == "There is no profile Play")
            #expect(asked().count == 1)
        }
    }

    @Test func mintsOwnCommands() async throws {
        try await run { live, mint, _ in
            #expect(await problem { try mint.perform("no such thing") } == "Mint has no command no such thing")
            let before = live.said.count, command = try #require(mint.allCommands.first { $0.id == "review.line" } ?? mint.allCommands.first { $0.id.hasPrefix("review.") })
            try mint.perform(command.title.uppercased())
            try await live.wait("the command") { live.said.count > before }
        }
    }
}
