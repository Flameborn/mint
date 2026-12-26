import Foundation
import Synchronization

/// Stands between a terminal and its engine, and notices when tmux starts in control mode there.
/// From then on the bytes are tmux's, until it ends.
public final class TmuxStream: TerminalConnection {
    private let terminal: any TerminalConnection
    private struct State {
        var control: TmuxControl?
        /// How much of `start` was seen.
        var matched = 0
    }
    private let state = Mutex(State())
    private static let start = Array("\u{1b}P1000p".utf8)

    public init(_ terminal: any TerminalConnection) { self.terminal = terminal }

    /// Runs on the reading thread. `plain` gets what is for the engine; `started` makes the reader for tmux.
    public func process(_ bytes: UnsafeRawBufferPointer, plain: (UnsafeRawBufferPointer) -> Void, started: (_ output: @escaping @Sendable (Data) -> Void, _ isAlone: @escaping @Sendable () -> Bool) -> TmuxControl) {
        var owned: Data?
        while true {
            var next: Data?
            func step(_ bytes: UnsafeRawBufferPointer) {
                guard !bytes.isEmpty else { return }
                if let control = state.withLock({ $0.control }) {
                    guard let left = control.process(bytes) else { return }
                    state.withLock { $0.control = nil }
                    next = left
                    return
                }
                let (before, after) = split(bytes, plain)
                if let before, !before.isEmpty { plain(before) }
                guard let after else { return }
                let terminal = terminal, hadProgram = terminal.foregroundProcess != nil
                let control = started({ terminal.write($0) }, { hadProgram && terminal.foregroundProcess == nil })
                state.withLock { $0.control = control }
                next = Data(after)
            }
            if let owned { owned.withUnsafeBytes(step) } else { step(bytes) }
            guard let next, !next.isEmpty else { return }
            owned = next
        }
    }

    /// The bytes before the start, and those behind it when it is there.
    private func split(_ bytes: UnsafeRawBufferPointer, _ plain: (UnsafeRawBufferPointer) -> Void) -> (UnsafeRawBufferPointer?, UnsafeRawBufferPointer?) {
        var matched = state.withLock { $0.matched }, index = 0
        defer { state.withLock { $0.matched = matched } }
        if matched > 0 {
            // Began in the bytes before.
            while index < bytes.count, matched < Self.start.count, bytes[index] == Self.start[matched] { matched += 1; index += 1 }
            if matched == Self.start.count {
                matched = 0
                return (nil, UnsafeRawBufferPointer(rebasing: bytes[index...]))
            }
            if index == bytes.count { return (nil, nil) }
            Self.start[..<matched].withUnsafeBytes { plain($0) }
            matched = 0
        }
        let rest = UnsafeRawBufferPointer(rebasing: bytes[index...])
        if let found = memmem(rest.baseAddress!, rest.count, Self.start, Self.start.count) {
            let at = rest.baseAddress!.distance(to: UnsafeRawPointer(found))
            return (UnsafeRawBufferPointer(rebasing: rest[..<at]), UnsafeRawBufferPointer(rebasing: rest[(at + Self.start.count)...]))
        }
        for count in stride(from: min(Self.start.count - 1, rest.count), to: 0, by: -1) where rest[(rest.count - count)...].elementsEqual(Self.start[..<count]) {
            matched = count
            return (UnsafeRawBufferPointer(rebasing: rest[..<(rest.count - count)]), nil)
        }
        return (rest, nil)
    }

    // MARK: The terminal

    /// What is typed must not get between the commands for tmux.
    public func write(_ data: Data) { if state.withLock({ $0.control == nil }) { terminal.write(data) } }
    public func resize(columns: Int, rows: Int, width: Int, height: Int) { terminal.resize(columns: columns, rows: rows, width: width, height: height) }
    public var isReadingPassword: Bool { terminal.isReadingPassword }
    public var foregroundProcess: pid_t? { terminal.foregroundProcess }
    public var foregroundProgram: String? { terminal.foregroundProgram }
    public func hangUp() { terminal.hangUp() }
}
