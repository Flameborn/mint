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
}
