import Foundation
import Synchronization

/// tmux in control mode (tmux -CC): it draws nothing, but tells of its windows and panes in lines of
/// text and takes commands. The bytes are read on the thread of the terminal that tmux runs in, and
/// each pane's output goes straight to the pane's engine there.
///
/// Whatever arrives is untrusted, since any program can print the sequence that starts this. So
/// only numbers from it are ever sent back, never names.
public final class TmuxControl: Sendable {
    public enum Event: Sendable, Equatable {
        /// tmux is there and takes commands.
        case started
        case windowAdded(Int)
        case windowClosed(Int)
        case windowRenamed(Int, String)
        /// All panes, and those shown: one of them, when it is zoomed.
        case layout(window: Int, TmuxLayout, shown: TmuxLayout, isZoomed: Bool)
        case sessionChanged(id: Int?, String)
        /// Any session; old versions leave out which.
        case sessionRenamed(id: Int?, String)
        case ended(reason: String)
    }

    public typealias Reply = @Sendable (_ blocks: [[Data]]?, _ problem: String) -> Void

    private struct Waiting {
        var left: Int
        var blocks: [[Data]] = []
        let reply: Reply?
    }

    /// Only the reading thread uses it.
    private struct Input {
        var line = Data()
        /// The number of the reply being read, and its lines.
        var block: (number: Data, isOurs: Bool, lines: [Data], size: Int)?
        var hasStarted = false
        var hasEnded = false
    }

    private let input = Mutex(Input())
    private let waiting = Mutex<[Waiting]>([])
    private let panes = Mutex<[Int: TmuxPane]>([:])
    private let isAborted = Atomic(false)
    private let output: @Sendable (Data) -> Void
    private let isAlone: @Sendable () -> Bool
    private let onEvent: @Sendable (Event) -> Void
    private static let longestLine = 20_000_000

    /// `isAlone`: whether the shell is in front again, so that tmux or ssh must be gone.
    public init(output: @escaping @Sendable (Data) -> Void, isAlone: @escaping @Sendable () -> Bool = { false }, onEvent: @escaping @Sendable (Event) -> Void) {
        self.output = output
        self.isAlone = isAlone
        self.onEvent = onEvent
    }

    // MARK: Commands

    /// Commands that run together, with nothing in between. `reply` runs on the reading thread, in the
    /// order of the output: with a block of lines from each, or nil when one failed. `blocks`: when it is not one from each.
    public func send(_ commands: [String], blocks: Int? = nil, reply: Reply? = nil) {
        guard !commands.isEmpty else { return }
        waiting.withLock {
            guard !isAborted.load(ordering: .relaxed) else { return }
            $0.append(Waiting(left: blocks ?? commands.count, reply: reply))
            // In the same order as what is waited for.
            output(Data((commands.joined(separator: " ; ") + "\n").utf8))
        }
    }

    public func send(_ command: String, reply: Reply? = nil) { send([command], reply: reply) }

    /// Leaves without tmux's consent, when it does not answer.
    public func abort() { isAborted.store(true, ordering: .relaxed) }

    // MARK: Panes

    public func add(_ pane: TmuxPane) { panes.withLock { $0[pane.id] = pane } }
    public func remove(_ id: Int) { _ = panes.withLock { $0.removeValue(forKey: id) } }
    private func pane(_ id: Int) -> TmuxPane? { panes.withLock { $0[id] } }

    // MARK: Reading

    /// Returns what no longer belongs to tmux once it is over, nil while it goes on.
    public func process(_ bytes: UnsafeRawBufferPointer) -> Data? {
        input.withLock { input in
            var start = 0
            while start < bytes.count {
                if isAborted.load(ordering: .relaxed) {
                    end(&input, "")
                    return Data(bytes[start...])
                }
                let end = bytes[start...].firstIndex(of: 0x0a) ?? bytes.count
                if input.line.count + end - start > Self.longestLine {
                    self.end(&input, "it sent a line without an end")
                    return Data(bytes[start...])
                }
                input.line.append(contentsOf: bytes[start..<end])
                guard end < bytes.count else { break }
                start = end + 1
                while input.line.last == 0x0d { input.line.removeLast() }
                let line = input.line
                input.line = Data()
                if let left = read(line, &input) { return left + Data(bytes[start...]) }
            }
            // The rest of a broken connection's words has no line end, for example a shell's prompt.
            if !input.line.isEmpty || input.block != nil, isAlone() {
                let left = input.line
                end(&input, "the connection was lost")
                return left
            }
            return nil
        }
    }

    private func end(_ input: inout Input, _ reason: String) {
        guard !input.hasEnded else { return }
        input.hasEnded = true
        isAborted.store(true, ordering: .relaxed)
        let left = waiting.withLock { all in
            defer { all = [] }
            return all
        }
        for one in left { one.reply?(nil, "tmux has ended") }
        onEvent(.ended(reason: reason))
    }

    private func read(_ line: Data, _ input: inout Input) -> Data? {
        if let block = input.block {
            let isEnd = line.starts(with: "%end ".utf8), isError = line.starts(with: "%error ".utf8)
            if isEnd || isError, line.dropFirst(isEnd ? 5 : 7) == block.number {
                input.block = nil
                if block.isOurs { answer(block.lines, isError: isError) }
                if !input.hasStarted {
                    input.hasStarted = true
                    onEvent(.started)
                }
            } else {
                input.block!.size += line.count
                if input.block!.size < 200_000_000 { input.block!.lines.append(line) }
            }
            return nil
        }
        guard line.first == 0x25 else {
            if line.isEmpty { return nil }
            // tmux says nothing without a percent sign: this is ssh's last word, or the shell's.
            end(&input, "the connection was lost")
            return line + Data("\r\n".utf8)
        }
        if line.starts(with: "%output %".utf8) {
            deliver(line.dropFirst(9), from: nil)
            return nil
        }
        if line.starts(with: "%extended-output %".utf8) {
            deliver(line.dropFirst(18), from: " : ")
            return nil
        }
        let text = String(decoding: line, as: UTF8.self), words = text.split(separator: " ", omittingEmptySubsequences: false)
        func id(_ index: Int, _ sign: Character) -> Int? { words.indices.contains(index) ? Self.id(words[index], sign) : nil }
        func rest(_ index: Int) -> String { words.count > index ? Self.clean(words[index...].joined(separator: " ")) : "" }
        switch words[0] {
        case "%begin":
            // Old versions say 1 for all; the first block, for the command that started tmux, comes before Mint asks anything.
            input.block = (line.dropFirst(7), input.hasStarted && words.last != "0", [], 0)
        case "%exit":
            end(&input, rest(1))
            return Data()
        case "%window-add": if let window = id(1, "@") { onEvent(.windowAdded(window)) }
        case "%window-close", "%unlinked-window-close": if let window = id(1, "@") { onEvent(.windowClosed(window)) }
        case "%window-renamed": if let window = id(1, "@") { onEvent(.windowRenamed(window, rest(2))) }
        case "%layout-change":
            guard let window = id(1, "@"), words.count > 2, let layout = TmuxLayout(words[2]) else { break }
            tell(window, layout, shown: words.count > 3 ? TmuxLayout(words[3]) ?? layout : layout, isZoomed: words.count > 4 && words[4].contains("Z"))
        case "%session-changed": onEvent(.sessionChanged(id: id(1, "$"), rest(2)))
        case "%session-renamed": onEvent(.sessionRenamed(id: id(1, "$"), id(1, "$") != nil ? rest(2) : rest(1)))
        case "%subscription-changed":
            // name $session @window index %pane : value
            guard words.count > 6, words[1] == "mint", let pane = id(5, "%") else { break }
            self.pane(pane)?.told(rest(7))
        default: break
        }
        return nil
    }

    /// Also for what a list of windows says. The engines are resized here, before any output that is made for the new size.
    public func tell(_ window: Int, _ layout: TmuxLayout, shown: TmuxLayout, isZoomed: Bool) {
        for pane in shown.panes { self.pane(pane.id)?.resized(columns: pane.columns, rows: pane.rows) }
        onEvent(.layout(window: window, layout, shown: shown, isZoomed: isZoomed))
    }

    private func answer(_ lines: [Data], isError: Bool) {
        let done: Waiting? = waiting.withLock { all in
            guard !all.isEmpty else { return nil }
            all[0].blocks.append(lines)
            all[0].left -= 1
            // After a failure tmux leaves out the rest of the line.
            return isError || all[0].left == 0 ? all.removeFirst() : nil
        }
        guard let done else { return }
        done.reply?(isError ? nil : done.blocks, isError ? Self.clean(lines.map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")) : "")
    }

    private func deliver(_ text: Data, from sign: String?) {
        guard let space = text.firstIndex(of: 0x20), let id = Int(String(decoding: text[..<space], as: UTF8.self)), let pane = pane(id) else { return }
        var start = space + 1
        if let sign {
            guard let found = text[space...].firstRange(of: Data(sign.utf8)) else { return }
            start = found.upperBound
        }
        pane.received(Self.unescaped(text[start...]))
    }

    /// The number in "@3" or "%4".
    public static func id(_ word: some StringProtocol, _ sign: Character) -> Int? {
        guard word.first == sign, word.count < 11, word.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(word.dropFirst())
    }

    /// Names are spoken and shown.
    public static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .control && $0.properties.generalCategory != .format }.prefix(200)))
    }

    /// "\015" stands for a byte; the backslash itself comes as "\134".
    static func unescaped(_ text: Data) -> [UInt8] {
        text.withUnsafeBytes { bytes in
            var result: [UInt8] = []
            result.reserveCapacity(bytes.count)
            var index = 0
            func digit(_ at: Int) -> Int? { at < bytes.count && (0x30...0x37).contains(bytes[at]) ? Int(bytes[at]) - 0x30 : nil }
            while index < bytes.count {
                if bytes[index] == 0x5c, let a = digit(index + 1), let b = digit(index + 2), let c = digit(index + 3), a < 4 {
                    result.append(UInt8(a << 6 | b << 3 | c))
                    index += 4
                } else {
                    result.append(bytes[index])
                    index += 1
                }
            }
            return result
        }
    }
}
