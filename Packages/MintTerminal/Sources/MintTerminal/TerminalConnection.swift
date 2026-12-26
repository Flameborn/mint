import Darwin
import Foundation

/// What a session writes to: a shell of its own, or a pane of tmux.
public protocol TerminalConnection: AnyObject, Sendable {
    func write(_ data: Data)
    func resize(columns: Int, rows: Int, width: Int, height: Int)
    var isReadingPassword: Bool { get }
    var foregroundProcess: pid_t? { get }
    /// Nil when the shell itself is in front.
    var foregroundProgram: String? { get }
    func hangUp()
}

extension PseudoTerminal: TerminalConnection {}
