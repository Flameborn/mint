import Foundation
import MintCore
import MintTerminal

/// A line that waits for something to be typed, such as "[sudo] password for me:".
public struct PasswordPrompt: Equatable, Sendable {
    public var row: Int
    public var text: String

    /// The line of the cursor, when it can be such a question: it ends with a colon, and nothing is typed yet.
    public init?(_ engine: TerminalEngine) {
        let screen = engine.snapshot()
        guard !screen.isAlternate, screen.rows.indices.contains(screen.cursorRow) else { return nil }
        let row = screen.rows[screen.cursorRow], text = row.trimmedText
        guard text.count <= 300, text.last == ":" || text.last == "\u{FF1A}", screen.cursorColumn >= (row.cells.lastIndex { !$0.text.isEmpty && $0.text != " " } ?? 0),
              !row.cells.contains(where: { $0.content != .output && !$0.text.isEmpty }) else { return nil }
        self.row = engine.cursor.row
        self.text = text
    }

    private static let words = ["password", "passphrase", "passcode", "passwort", "kennwort", "jelsz\u{F3}", "contrase\u{F1}a", "mot de passe", "senha", "palavra-passe", "wachtwoord",
                                "l\u{F6}senord", "adgangskode", "passord", "salasana", "has\u{142}o", "heslo", "parol", "\u{15F}ifre", "\u{43F}\u{430}\u{440}\u{43E}\u{43B}\u{44C}",
                                "\u{30D1}\u{30B9}\u{30EF}\u{30FC}\u{30C9}", "\u{5BC6}\u{7801}", "\u{5BC6}\u{78BC}", "\u{C554}\u{D638}"]

    /// By its words, for where the terminal cannot be asked.
    public var namesPassword: Bool { Self.words.contains { text.range(of: $0, options: .caseInsensitive) != nil } }
}
