import Darwin
import Foundation

/// What a session writes to: a shell of its own, or a pane of tmux.
public protocol TerminalConnection: AnyObject, Sendable {
    func write(_ data: Data)
    func resize(columns: Int, rows: Int, width: Int, height: Int)
    /// Nil when it cannot be known from here.
    var inputMode: InputMode? { get }
    var foregroundProcess: pid_t? { get }
    /// Nil when the shell itself is in front.
    var foregroundProgram: String? { get }
    func hangUp()
}

extension PseudoTerminal: TerminalConnection {}

extension TerminalConnection {
    /// Whether what is typed is not shown: a password prompt.
    public var isReadingPassword: Bool { inputMode == .password }
}

/// How the program in front takes what is typed. Line editors such as Fish's turn the echo off too, but
/// they also leave line mode, which password prompts do not.
public enum InputMode: String, Sendable {
    /// Whole lines, not shown.
    case password
    /// Whole lines.
    case lines
    /// Each key, by a program that shows what it wants: an editor, or ssh, whose server decides.
    case keys

    init?(descriptor: Int32) {
        var state = termios()
        guard tcgetattr(descriptor, &state) == 0 else { return nil }
        self = state.c_lflag & tcflag_t(ICANON) == 0 ? .keys : state.c_lflag & tcflag_t(ECHO) == 0 ? .password : .lines
    }

    /// Of another terminal of this user on this Mac.
    init?(terminal path: String) {
        guard Self.isTerminal(path) else { return nil }
        let descriptor = open(path, O_RDONLY | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        self.init(descriptor: descriptor)
    }

    /// "/dev/ttys003" or "/dev/pts/3"; paths come from servers and are used in commands.
    public static func isTerminal(_ path: String) -> Bool { path.wholeMatch(of: /\/dev\/(tty[a-zA-Z0-9]{1,8}|pts\/[0-9]{1,8})/) != nil }

    /// The brackets are in pairs, or old shells take one for the end of "$(".
    /// For sh on any system: says the mode of a terminal, given as a path or a format of tmux.
    public static func script(_ terminal: String) -> String {
        "s=\" $(stty -a < \(terminal) 2>/dev/null | tr -s '[:space:];' ' ') \"; case $s in (*' -icanon '*) echo keys;; (*' icanon '*) case $s in (*' -echo '*) echo password;; (*) echo lines;; esac;; esac"
    }
}
