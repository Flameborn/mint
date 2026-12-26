import Foundation
import MintCore
import MintReader
import MintTerminal
import Testing

private let fish = "/opt/homebrew/bin/fish"

/// The user's daily shell for real: what Mint says while Fish suggests, completes and runs.
@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: fish)))
struct FishTests {
    @Test func typingSuggestionsCompletionsAndHistory() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mint-fish-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let config = home.appendingPathComponent(".config/fish")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try "set -g fish_color_search_match --reverse\n".write(to: config.appendingPathComponent("config.fish"), atomically: true, encoding: .utf8)
        let engine = TerminalEngine(columns: 80, rows: 24, scrollbackLines: 1000, version: "test")
        let launch = ShellLaunch(shell: fish, folder: home.path, version: "0",
                                 base: ["HOME": home.path, "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "USER": "x"])
        let pty = try PseudoTerminal(executable: fish, arguments: launch.arguments, environment: launch.environment, folder: home.path, columns: 80, rows: 24)
        pty.startReading(onOutput: { pty.write(engine.process($0).reply) }, onExit: { _ in })
        defer { pty.hangUp() }
        let reader = ScreenReader(engine: engine)

        /// Presses a key and collects what is said until `done` or two seconds passed.
        func press(_ kind: KeyKind, _ bytes: String, until done: ([String]) -> Bool) async throws -> [String] {
            reader.keyPressed(kind)
            pty.write(Data(bytes.utf8))
            var said: [String] = []
            for _ in 0..<100 where !done(said) {
                try await Task.sleep(for: .milliseconds(20))
                said += reader.update().map(\.text)
            }
            return said
        }
        for _ in 0..<200 where !engine.snapshot().rows.contains(where: { $0.cells.contains { $0.content == .prompt } }) {
            try await Task.sleep(for: .milliseconds(20))
        }
        _ = reader.update()

        for letter in "echo hello" { #expect(try await press(.character, String(letter)) { !$0.isEmpty } == [letter == " " ? "space" : String(letter)]) }
        let ran = try await press(.enter, "\r") { $0.count >= 2 }
        #expect(ran.first == "hello", "\(ran)")

        // The suggestion is not echoed, but known.
        #expect(try await press(.character, "e") { !$0.isEmpty } == ["e"])
        for _ in 0..<50 where reader.suggestedCommand == nil {
            try await Task.sleep(for: .milliseconds(20))
            #expect(reader.update().isEmpty)
        }
        #expect(reader.suggestedCommand == "echo hello")
        #expect(try await press(.right, "\u{1b}[C") { !$0.isEmpty } == ["cho hello"])

        #expect(try await press(.other, "\u{15}") { !$0.isEmpty } == ["blank"])
        #expect(try await press(.up, "\u{1b}[A") { !$0.isEmpty } == ["echo hello"])
        _ = try await press(.other, "\u{15}") { !$0.isEmpty }

        // With something typed, Fish searches for it and highlights it in the command it found. The
        // command it suggests already is left out.
        for command in ["echo one two", "echo three"] {
            for letter in command { _ = try await press(.character, String(letter)) { !$0.isEmpty } }
            _ = try await press(.enter, "\r") { $0.count >= 2 }
        }
        for letter in "ech" { _ = try await press(.character, String(letter)) { !$0.isEmpty } }
        for _ in 0..<50 where reader.suggestedCommand == nil {
            try await Task.sleep(for: .milliseconds(20))
            _ = reader.update()
        }
        #expect(reader.suggestedCommand == "echo three")
        #expect(try await press(.up, "\u{1b}[A") { !$0.isEmpty } == ["echo one two"])
        #expect(try await press(.up, "\u{1b}[A") { !$0.isEmpty } == ["echo hello"])
        #expect(try await press(.down, "\u{1b}[B") { !$0.isEmpty } == ["echo one two"])
        #expect(try await press(.down, "\u{1b}[B") { !$0.isEmpty } == ["ech"])
        _ = try await press(.other, "\u{15}") { !$0.isEmpty }

        // Tab lists the completions, then moves through them; Fish shows the chosen one inverse.
        for letter in "git sta" { _ = try await press(.character, String(letter)) { !$0.isEmpty } }
        let list = try await press(.tab, "\t") { !$0.isEmpty }
        #expect(list.joined().contains("stash") && list.joined().contains("status"), "\(list)")
        let first = try await press(.tab, "\t") { !$0.isEmpty }
        #expect(first.first?.hasPrefix("stash") == true && first.count == 1, "\(first)")
        let second = try await press(.right, "\u{1b}[C") { !$0.isEmpty }
        #expect(second.first?.hasPrefix("status") == true && second.count == 1, "\(second)")
    }
}
