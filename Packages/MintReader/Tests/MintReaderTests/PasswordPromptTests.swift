import MintTerminal
@testable import MintReader
import Testing

struct PasswordPromptTests {
    private func prompt(_ text: String) -> PasswordPrompt? {
        let engine = TerminalEngine(columns: 60, rows: 5, scrollbackLines: 100, version: "Mint test")
        engine.process(text)
        return PasswordPrompt(engine)
    }

    @Test func questions() {
        for text in ["[sudo] password for me: ", "me@host's password:", "line\r\nEnter passphrase for key '/a': ", "Jelsz\u{F3}: ", "Password: "] { #expect(prompt(text)?.namesPassword == true, "\(text)") }
        #expect(prompt("Name: ")?.namesPassword == false)
        // Nothing asked, an answer begun, the shell's own prompt, a program with a screen of its own.
        for text in ["", "done", "Password: a", "Password:\r\n", "\u{1b}]133;A\u{7}password: \u{1b}]133;B\u{7}", "\u{1b}[?1049hPassword: "] { #expect(prompt(text) == nil, "\(text)") }
    }
}
