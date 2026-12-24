import Foundation
import MintCore
import MintReader
import MintTerminal
import Testing

/// Right-hand prompts of the real shells: each draws its own way, and none may count as typed.
@MainActor
struct RightPromptTests {
    nonisolated static let shells = [("/bin/zsh", ".zshrc", "PS1='> '; RPROMPT='st %?'"),
                         ("/opt/homebrew/bin/fish", ".config/fish/config.fish", "function fish_prompt; echo '> '; end; function fish_right_prompt; echo st $status; end")]
        .filter { FileManager.default.isExecutableFile(atPath: $0.0) }

    @Test(arguments: shells) func isNotTyped(_ shell: (path: String, file: String, text: String)) async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mint-right-\(UUID().uuidString)")
        let file = home.appendingPathComponent(shell.file)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(shell.text.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: home) }
        let engine = TerminalEngine(columns: 60, rows: 10, scrollbackLines: 100, version: "test")
        let launch = ShellLaunch(shell: shell.path, folder: home.path, version: "0", base: ["HOME": home.path, "PATH": "/usr/bin:/bin"])
        let pty = try PseudoTerminal(executable: launch.executable, arguments: launch.arguments, environment: launch.environment,
                                     folder: home.path, columns: 60, rows: 10)
        pty.startReading(onOutput: { pty.write(engine.process($0).reply) }, onExit: { _ in })
        defer { pty.hangUp() }
        let reader = ScreenReader(engine: engine)
        for _ in 0..<300 where !engine.snapshot().rows.contains(where: { $0.trimmedText.hasSuffix("st 0") }) { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        _ = reader.update()
        for letter in ["a", "b"] {
            reader.keyPressed(.character)
            pty.write(Data(letter.utf8))
            var said: [String] = []
            for _ in 0..<100 where said.isEmpty {
                try await Task.sleep(for: .milliseconds(20))
                said = reader.update().map(\.text)
            }
            #expect(said == [letter])
        }
        #expect(reader.typedText == "ab")
    }
}
