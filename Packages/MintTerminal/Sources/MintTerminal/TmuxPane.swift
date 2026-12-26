import Foundation
import Synchronization

/// A pane of tmux as a terminal of its own. tmux answers what programs ask of the terminal, so the
/// answers of Mint's engine are dropped.
public final class TmuxPane: TerminalConnection {
    public let id: Int
    private let control: TmuxControl
    private let engine: TerminalEngine
    /// On another machine, whose terminals cannot be asked from here.
    private let isRemote: Bool
    private let onEvents: @Sendable ([TerminalEvent]) -> Void

    private struct State {
        /// Output before the screen was fetched is on that screen.
        var isFilled = false
        var name = TitleFilter()
        var columns = 80
        var rows = 24
        var cell = (width: 10, height: 20)
        var program: String?
        var terminal = ""
    }
    private let state = Mutex(State())

    /// `onEvents` runs on the reading thread.
    public init(id: Int, control: TmuxControl, engine: TerminalEngine, columns: Int, rows: Int, isRemote: Bool = false, onEvents: @escaping @Sendable ([TerminalEvent]) -> Void) {
        self.id = id
        self.control = control
        self.engine = engine
        self.isRemote = isRemote
        self.onEvents = onEvents
        state.withLock { ($0.columns, $0.rows) = (columns, rows) }
        _ = engine.resize(columns: columns, rows: rows, cellWidth: 10, cellHeight: 20)
        control.add(self)
    }

    // MARK: To tmux

    public func write(_ data: Data) {
        // As numbers: nothing typed can be taken for a command.
        var start = data.startIndex
        while start < data.endIndex {
            let end = min(start + 400, data.endIndex)
            control.send("send-keys -t %\(id) -H " + data[start..<end].map { String($0, radix: 16) }.joined(separator: " "))
            start = end
        }
    }

    /// The size is tmux's to decide.
    public func resize(columns: Int, rows: Int, width: Int, height: Int) {}
    public func hangUp() { control.remove(id) }
    public var inputMode: InputMode? { isRemote ? nil : InputMode(terminal: state.withLock { $0.terminal }) }

    /// The mode on the machine of tmux, which is asked. `done` runs on the reading thread.
    public func askInputMode(_ done: @escaping @Sendable (InputMode?) -> Void) {
        // tmux only gives back whether a command succeeded, so it is asked for each. It answers one
        // question with two blocks: its own, and that of what it chose.
        @Sendable func ask(_ mode: InputMode, _ next: @escaping @Sendable () -> Void) {
            let test = "[ \"$(" + InputMode.script("#{pane_tty}") + ")\" = \(mode.rawValue) ]"
            control.send(["if-shell -t %\(id) \(TmuxShell.quoted(test)) 'display-message -p yes' 'display-message -p no'"], blocks: 2) { blocks, _ in
                if blocks?.last?.first == Data("yes".utf8) { done(mode) } else { next() }
            }
        }
        ask(.password) { ask(.lines) { ask(.keys) { done(nil) } } }
    }
    /// The folder of the program in front, by tmux's word. `done` runs on the reading thread.
    public func askFolder(_ done: @escaping @Sendable (String?) -> Void) {
        control.send(["display-message -p -t %\(id) '#{pane_current_path}'"]) { blocks, _ in
            let path = blocks?.first?.first.map { String(decoding: $0, as: UTF8.self) }
            done(path?.hasPrefix("/") == true ? path : nil)
        }
    }

    public var foregroundProcess: pid_t? { nil }

    private static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "mksh", "tcsh", "csh", "ash", "nu", "elvish", "xonsh", "pwsh"]
    private var program: String? { state.withLock { $0.program } }
    public var foregroundProgram: String? { program.flatMap { Self.shells.contains($0) ? nil : $0 } }
    /// The shell, while it is in front.
    public var shell: String? { program.flatMap { Self.shells.contains($0) ? $0 : nil } }

    public static let subscription = "refresh-client -B 'mint:%*:#{pane_tty} #{pane_current_command}'"

    // MARK: From tmux, on the reading thread

    /// "/dev/ttys003 vim"
    func told(_ text: String) {
        let words = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        let program = words.count == 2 ? String(words[1]) : ""
        // A login shell has a dash before its name.
        state.withLock {
            $0.terminal = String(words.first ?? "")
            $0.program = program.isEmpty ? nil : program.hasPrefix("-") ? String(program.dropFirst()) : program
        }
        onEvents([])
    }

    /// For pictures; it counts from the next change of size on.
    public func setCell(width: Int, height: Int) { state.withLock { $0.cell = (max(1, width), max(1, height)) } }

    func resized(columns: Int, rows: Int) {
        let cell = state.withLock { state in
            (state.columns, state.rows) = (columns, rows)
            return state.cell
        }
        _ = engine.resize(columns: columns, rows: rows, cellWidth: cell.width, cellHeight: cell.height)
        onEvents([])
    }

    func received(_ bytes: [UInt8]) {
        let plain: [UInt8]? = state.withLock { $0.isFilled ? $0.name.without(bytes) : nil }
        guard let plain, !plain.isEmpty else { return }
        onEvents(plain.withUnsafeBytes { engine.process($0).events })
    }

    private static let fields = ["history_size", "cursor_x", "cursor_y", "alternate_on", "alternate_saved_x", "alternate_saved_y", "cursor_flag", "keypad_cursor_flag",
                                 "keypad_flag", "bracket_paste_flag", "mouse_standard_flag", "mouse_button_flag", "mouse_any_flag", "mouse_sgr_flag",
                                 "scroll_region_upper", "scroll_region_lower", "pane_width", "pane_height", "pane_tty", "pane_current_command"]

    /// Fetches what is in the pane already. `done` runs on the reading thread, right after it was put
    /// in; what comes later is output.
    public func fill(historyLines: Int, done: @escaping @Sendable () -> Void) {
        let target = "-t %\(id)"
        control.send([
            "display-message -p \(target) '" + Self.fields.map { "#{\($0)}" }.joined(separator: ",") + "'",
            "capture-pane -peqJ \(target) -S -\(max(1, historyLines)) -E -1",
            "capture-pane -peqJ \(target)",
            "capture-pane -peqJ -a \(target)",
        ]) { [weak self] blocks, _ in
            guard let self else { return }
            if let blocks, blocks.count == 4 { put(blocks) }
            state.withLock { $0.isFilled = true }
            done()
        }
    }

    private func put(_ blocks: [[Data]]) {
        let values = String(decoding: blocks[0].first ?? Data(), as: UTF8.self).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        func text(_ name: String) -> String { Self.fields.firstIndex(of: name).flatMap { values.indices.contains($0) ? values[$0] : nil } ?? "" }
        func number(_ name: String) -> Int { min(max(Int(text(name)) ?? 0, 0), 1_000_000) }
        func isOn(_ name: String) -> Bool { text(name) == "1" }
        if number("pane_width") > 0, number("pane_height") > 0 { resized(columns: min(number("pane_width"), 10_000), rows: min(number("pane_height"), 10_000)) }
        told(text("pane_tty") + " " + TmuxControl.clean(text("pane_current_command")))

        let isAlternate = isOn("alternate_on")
        let history = number("history_size") > 0 ? blocks[1] : [], lineEnd = Data("\r\n".utf8)
        var data = Data()
        func add(_ text: String) { data.append(contentsOf: text.utf8) }
        func add(_ lines: [Data]) { data.append(contentsOf: lines.joined(separator: lineEnd)) }
        add(history + (isAlternate ? blocks[3] : blocks[2]))
        if isAlternate {
            add("\u{1b}[m\u{1b}[\(number("alternate_saved_y") + 1);\(number("alternate_saved_x") + 1)H\u{1b}[?1049h\u{1b}[H")
            add(blocks[2])
        }
        add("\u{1b}[m")
        let top = number("scroll_region_upper"), bottom = number("scroll_region_lower")
        if bottom > top, top > 0 || bottom < number("pane_height") - 1 { add("\u{1b}[\(top + 1);\(bottom + 1)r") }
        add("\u{1b}[\(number("cursor_y") + 1);\(number("cursor_x") + 1)H")
        for (name, code) in [("keypad_cursor_flag", "?1"), ("bracket_paste_flag", "?2004"), ("mouse_standard_flag", "?1000"), ("mouse_button_flag", "?1002"),
                             ("mouse_any_flag", "?1003"), ("mouse_sgr_flag", "?1006")] where isOn(name) { add("\u{1b}[\(code)h") }
        if isOn("keypad_flag") { add("\u{1b}=") }
        if text("cursor_flag") == "0" { add("\u{1b}[?25l") }
        // Nothing of this is new, a bell least of all.
        _ = data.withUnsafeBytes { engine.process($0) }
    }
}

/// Programs in tmux name its window with "\ek...\e\\", which no other terminal knows.
struct TitleFilter {
    private var sawEscape = false
    private var isInside = false

    mutating func without(_ bytes: [UInt8]) -> [UInt8] {
        if !sawEscape, !isInside, !bytes.contains(0x1b) { return bytes }
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count + 1)
        for byte in bytes {
            if sawEscape {
                sawEscape = false
                if isInside {
                    isInside = false
                    // Something else begins instead of the end.
                    if byte != 0x5c { result += [0x1b, byte] }
                } else if byte == 0x6b {
                    isInside = true
                } else if byte == 0x1b {
                    result.append(byte)
                    sawEscape = true
                } else {
                    result += [0x1b, byte]
                }
            } else if byte == 0x1b {
                sawEscape = true
            } else if isInside {
                // A line end or a cancel: the name was broken off.
                if byte < 0x20 { isInside = false; result.append(byte) }
            } else {
                result.append(byte)
            }
        }
        return result
    }
}
