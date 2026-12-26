import AppKit
import MintCore
import MintTerminal
@testable import MintUI
import Testing

@MainActor @Suite(.serialized)
struct SentCommandTests {
    private func sent(_ text: String, toPrograms: Bool = false) -> SentCommand {
        var command = SentCommand()
        (command.text, command.alsoToPrograms) = (text, toPrograms)
        return command
    }

    @Test func aKeyRunsItAtAnEmptyPromptOnly() async throws {
        var s = MintSettings()
        s.sentCommands = [sent("echo se''nt")]
        try await LiveSession.run(s) { live in
            let commands = MintCommands(), key = KeyChord(.function(5))
            SentCommands(commands: commands).update(s.sentCommands)
            commands.assign(key, layer: .always, to: SentCommands.id(s.sentCommands[0]))
            let command = try #require(commands.command(for: key, reviewing: false))
            live.window.run(command)
            try await live.wait("what it printed") { live.said.contains("sent") }
            try await live.wait("its end") { live.session.runningCommand == nil }

            #expect(live.session.insertText("echo half") == nil)
            try await live.wait("the text") { live.session.engine.snapshot().rows.contains { $0.trimmedText.hasSuffix("echo half") } }
            live.window.run(command)
            #expect(live.said.last == "The command line is not empty")
        }
    }

    @Test func programsGetItOnlyWhenAsked() async throws {
        try await LiveSession.run { live in
            #expect(live.session.send(sent(" ")) == "This command has no text yet")
            live.session.type("cat")
            try await live.wait("cat") { live.session.foregroundProgram == "cat" }
            #expect(live.session.send(sent("hello")) == "cat is running")
            #expect(live.session.send(sent("hello", toPrograms: true)) == nil)
            try await live.wait("cat's answer") { live.session.engine.snapshot().rows.count { $0.trimmedText == "hello" } == 2 }
        }
    }

    @Test func passwordsNeverGetIt() async throws {
        try await LiveSession.run { live in
            live.session.type("read -s x")
            try await live.wait("the question") { live.session.isReadingPassword }
            #expect(live.session.send(sent("hello", toPrograms: true)) == "A password is asked for")
        }
    }

    @Test func commandsFollowTheSettings() throws {
        let commands = MintCommands(), own = SentCommands(commands: commands)
        BuiltinCommands.register(in: commands)
        var a = sent("make")
        own.update([a])
        let key = KeyChord(parsing: "Cmd+T")!, before = commands.command(for: key, reviewing: false)?.id
        #expect(SentCommandSettings.title(a, commands) == "make, no key")
        commands.assign(key, layer: .always, to: SentCommands.id(a))
        a.name = "Build"
        own.update([a])
        #expect(commands.command(for: key, reviewing: false)?.title == "Send Build" && SentCommandSettings.title(a, commands) == "Build, Cmd+T")
        own.update([])
        #expect(commands.command(for: key, reviewing: false)?.id == before && commands.keyOverrides.isEmpty)
        var s = MintSettings()
        s.sentCommands = [a]
        s.asksBeforeQuitting = false
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(s)) == s)
    }
}

@MainActor @Suite(.serialized)
struct QuitTests {
    @Test func theQuestion() {
        let one = QuitQuestion.alert(["vim"]), two = QuitQuestion.alert(["vim", "make"])
        #expect(one.messageText == "Quit while vim is running?" && two.messageText == "Quit while 2 commands are running?")
        #expect(two.informativeText == "Quitting ends them: vim, make.")
        #expect(one.buttons.map(\.title) == ["Quit", "Don't Quit"] && one.buttons[1].keyEquivalent == "\u{1b}")
        #expect(one.showsSuppressionButton && one.suppressionButton?.title == "Never ask again" && one.suppressionButton?.state == .off)
    }

    @Test func nothingIsAskedWithoutNeed() {
        let name = "mint-quit-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = SettingsStore(defaults: defaults)
        #expect(QuitQuestion.mayQuit(running: [], settings: settings))
        settings.value.asksBeforeQuitting = false
        #expect(QuitQuestion.mayQuit(running: ["vim"], settings: settings))
    }

    /// A loop of the shell has no program in front.
    @Test func commandsOfTheShellCountToo() async throws {
        try await LiveSession.run { live in
            #expect(live.window.runningPrograms.isEmpty)
            live.session.type("while [ ! -e done ]; do :; done")
            try await live.wait("the loop") { live.window.runningPrograms == ["while [ ! -e done ]; do :; done"] }
            #expect(live.session.foregroundProgram == nil)
            try Data().write(to: live.home.appendingPathComponent("done"))
            try await live.wait("its end") { live.window.runningPrograms.isEmpty }
            live.session.type("cat")
            try await live.wait("cat") { live.window.runningPrograms == ["cat"] }
        }
    }
}
