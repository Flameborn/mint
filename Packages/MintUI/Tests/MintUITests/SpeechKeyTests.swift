import MintCore
@testable import MintUI
import Testing

@MainActor
struct SpeechKeyTests {
    @Test func oneKeyTurnsReadingOffAndOn() async throws {
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        let command = try #require(commands.command(for: KeyChord(parsing: "Cmd+S")!, reviewing: false))
        try await LiveSession.run { live in
            live.window.run(command)
            #expect(live.said.last == "Speech off" && live.session.isQuiet)
            live.window.run(command)
            #expect(live.said.last == "Speech on" && !live.session.isQuiet)
        }
    }

    @Test func oneKeyTurnsPunctuationOffAndOn() async throws {
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        let command = try #require(commands.command(for: KeyChord(parsing: "Cmd+Option+U")!, reviewing: false))
        #expect(commands.command(for: KeyChord(parsing: "U")!, reviewing: true)?.id == command.id)
        try await LiveSession.run { live in
            live.window.run(command)
            live.window.applySettings()
            #expect(live.said.last == "Punctuation off" && !live.window.settingsValue.saysPunctuation)
            live.session.type("echo 'one > two'")
            try await live.wait("the line without its symbol") { live.said.contains("one two") }
            live.window.run(command)
            live.window.applySettings()
            #expect(live.said.last == "Punctuation on" && live.window.settingsValue.saysPunctuation)
            live.session.type("echo 'three > four'")
            try await live.wait("the line with its symbol") { live.said.contains("three greater four") }
        }
    }
}
