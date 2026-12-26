import AppKit
import MintCore
import MintSpeech
import MintTerminal

/// A tmux session that Mint shows with its own means: each window of tmux is a tab, each pane a pane.
/// It lives as long as tmux -CC runs in the terminal it was started in; detaching or losing the
/// connection closes the tabs, and what runs in tmux goes on.
@MainActor
final class TmuxSession {
    /// The name that Mint's own commands use.
    static let command = "tmux -CC new-session -A -s mint"

    final class Window {
        let id: Int
        var name = ""
        var layout: TmuxLayout?
        weak var controller: TerminalWindowController?
        init(id: Int) { self.id = id }
    }

    let control: TmuxControl
    private let speaker: Speaker
    /// The window tmux was started in, which its tabs join.
    private weak var home: TerminalWindowController?
    private(set) var name = ""
    private(set) var id: Int?
    /// Counts the sessions shown: an answer about the one before is of no use.
    private var turn = 0
    /// In tmux's order.
    private var windows: [Window] = []
    /// The first list of windows has come and its tabs are there.
    private(set) var isOpen = false
    private var hasEnded = false
    private var isDetaching = false
    /// What Mint opened itself gets the keys once it is there: windows, and panes by their window.
    private var wantedWindow: Int?
    private(set) var wantedPane: Int?
    private var sizes: [Int: (columns: Int, rows: Int)] = [:]
    /// Before tmux 3.4 all windows have one size.
    private var hasOwnSizes = true
    /// Set by the session it runs in.
    var onEnd: (() -> Void)?
    /// The connection of the ssh it runs through; set by the session it runs in.
    var findChannel: (() -> ServerChannel?)?
    /// To the machine that tmux runs on, once that is certain.
    private(set) var channel: ServerChannel?

    /// It runs on another machine: names in its output are not files of this Mac.
    let isRemote: Bool
    /// Starts a shell with Mint's scripts; empty when tmux is to start one its own way.
    private var shell = ""
    private let usesScripts: Bool

    init(control: TmuxControl, home: TerminalWindowController, speaker: Speaker, isRemote: Bool, usesScripts: Bool) {
        self.isRemote = isRemote
        self.usesScripts = usesScripts
        self.control = control
        self.home = home
        self.speaker = speaker
    }

    /// Runs commands and gives the answer to the main thread; nil when one failed.
    private func ask(_ commands: [String], _ done: @escaping @MainActor ([[Data]]?, String) -> Void) {
        control.send(commands) { blocks, problem in DispatchQueue.main.async { MainActor.assumeIsolated { done(blocks, problem) } } }
    }

    private func text(_ blocks: [[Data]]?) -> String? { blocks?.first?.first.map { String(decoding: $0, as: UTF8.self) } }

    /// Says why, when tmux refuses.
    private func order(_ command: String) {
        ask([command]) { [weak self] blocks, problem in
            guard let self, blocks == nil, !hasEnded else { return }
            speaker.say("tmux: \(problem)", interrupting: false)
        }
    }

    func handle(_ event: TmuxControl.Event) {
        guard !hasEnded else { return }
        switch event {
        case .started: start()
        case .sessionChanged(let id, let name):
            self.name = name
            guard let id, id != self.id else { break }
            let isOther = self.id != nil
            self.id = id
            if isOther { showOther() }
        case .sessionRenamed(let id, let name): if id == nil || id == self.id { self.name = name }
        case .windowAdded(let id): if isOpen { list([id]) }
        case .windowClosed(let id): close(id)
        case .windowRenamed(let id, let name):
            guard let window = window(id) else { break }
            window.name = name
            window.controller?.tmuxChanged()
        case .layout(let id, let layout, let shown, let isZoomed):
            guard let window = window(id) else { break }
            window.layout = layout
            window.controller?.show(layout, shown: shown, isZoomed: isZoomed)
        case .ended(let reason): ended(reason)
        }
    }

    private func window(_ id: Int) -> Window? { windows.first { $0.id == id } }

    /// tmux can run further away than the ssh of this Mac goes, behind another ssh or in a container.
    private func checkChannel() {
        guard isRemote, let found = findChannel?() else { return }
        ask(["display-message -p '#{pid} #{host}'"]) { [weak self] blocks, _ in
            let words = (self?.text(blocks) ?? "").split(separator: " ", maxSplits: 1)
            guard words.count == 2, let process = Int(words[0]), process > 1 else { return }
            let host = String(words[1])
            Task { if await found.runs(process, on: host) { self?.channel = found } }
        }
    }

    // MARK: Sessions

    func sessions(_ done: @escaping @MainActor ([TmuxSessionInfo]) -> Void) {
        ask(["list-sessions -F '\(TmuxSessionInfo.format)'"]) { blocks, _ in
            done((blocks?.first ?? []).compactMap { TmuxSessionInfo(String(decoding: $0, as: UTF8.self)) })
        }
    }

    /// tmux tells of the change, and its tabs take the place of these.
    func switchTo(_ id: Int) { order("switch-client -t '$\(id)'") }
    func end(session id: Int) { order("kill-session -t '$\(id)'") }

    /// `name` must be one that `TmuxSessionInfo.isName` allows.
    func startSession(_ name: String) {
        ask(["new-session -d -P -F '#{session_id}' -s \"\(name)\"\(shell)"]) { [weak self] blocks, problem in
            guard let self, !hasEnded else { return }
            guard let id = text(blocks).flatMap({ TmuxControl.id($0, "$") }) else { return speaker.say("tmux: \(problem)", interrupting: false) }
            switchTo(id)
        }
    }

    private func showOther() {
        turn += 1
        isOpen = false
        wantedWindow = nil
        wantedPane = nil
        sizes = [:]
        let all = windows
        windows = []
        for window in all { window.controller?.close() }
        list(nil)
    }

    // MARK: Start and end

    private func start() {
        // The time comes from tmux too: another machine's clock may be wrong.
        ask(["display-message -p '#{version}'", "display-message -p '%s #{session_created} #{session_windows} #{window_panes} #{session_attached} #{pane_id} #{pane_start_command}'", "show-options -gqv default-command"]) { [weak self] blocks, _ in
            guard let self, !hasEnded else { return }
            // "3.8a", "next-3.9"
            let numbers = (text(blocks) ?? "").split { !$0.isNumber && $0 != "." }.first?.split(separator: ".").compactMap { Int($0) } ?? []
            if let major = numbers.first, major < 3 {
                speaker.say("Mint needs tmux 3 or newer, this is \(TmuxControl.clean(text(blocks) ?? ""))", interrupting: false)
                return detach()
            }
            if numbers.count > 1, numbers[0] == 3, numbers[1] < 4 { hasOwnSizes = false }
            // First the size, or everything would be laid out twice.
            if let home {
                let size = home.roomForTmux(nil)
                control.send("refresh-client -C \(size.columns),\(size.rows)")
            }
            control.send(TmuxPane.subscription)
            checkChannel()
            // A command of the user's own for new windows stays.
            if usesScripts, blocks?.count == 3, blocks![2].allSatisfy(\.isEmpty), let argument = TmuxShell.argument() {
                shell = " " + argument
                startAgain(String(decoding: blocks![1].first ?? Data(), as: UTF8.self))
            }
            list(nil)
        }
    }

    /// A session that was made just now has one shell, which nobody has used: it starts again with Mint's scripts.
    private func startAgain(_ state: String) {
        let words = state.split(separator: " ", maxSplits: 6, omittingEmptySubsequences: false)
        guard words.count == 7, let now = Int(words[0]), let created = Int(words[1]), (0...10).contains(now - created), words[2...4].allSatisfy({ $0 == "1" }),
              let pane = TmuxControl.id(words[5], "%"), words[6].isEmpty else { return }
        control.send("respawn-pane -k -t %\(pane) -c '#{pane_current_path}'\(shell)")
    }

    /// The windows as tmux has them; `new` are those told of since.
    private func list(_ new: [Int]?) {
        let turn = turn
        ask(["list-windows -F '#{window_id} #{window_active} #{pane_id} #{window_layout} #{window_visible_layout} #{window_zoomed_flag} #{window_name}'"]) { [weak self] blocks, _ in
            guard let self, !hasEnded, turn == self.turn, let lines = blocks?.first else { return }
            var active: Window?, order: [Int] = []
            for line in lines {
                let words = String(decoding: line, as: UTF8.self).split(separator: " ", maxSplits: 6, omittingEmptySubsequences: false)
                guard words.count == 7, let id = TmuxControl.id(words[0], "@"), let layout = TmuxLayout(words[3]) else { continue }
                order.append(id)
                if new != nil, window(id) != nil { continue }
                guard windows.count < 100 else { break }
                let window = Window(id: id)
                window.name = TmuxControl.clean(String(words[6]))
                window.layout = layout
                windows.append(window)
                if words[1] == "1" { active = window }
                guard let controller = home?.openTmuxTab(self, window, after: windows.dropLast().last?.controller?.window) else { continue }
                window.controller = controller
                controller.show(layout, shown: TmuxLayout(words[4]) ?? layout, isZoomed: words[5] == "1", active: TmuxControl.id(words[2], "%"))
            }
            windows.sort { (order.firstIndex(of: $0.id) ?? .max) < (order.firstIndex(of: $1.id) ?? .max) }
            if new == nil {
                isOpen = true
                (active ?? windows.first)?.controller?.bringToFront()
                let count = windows.count
                speaker.say("tmux session \(name), \(count) tab\(count == 1 ? "" : "s")", interrupting: false)
            }
            showWanted()
        }
    }

    private func showWanted() {
        guard let wantedWindow, let controller = window(wantedWindow)?.controller else { return }
        self.wantedWindow = nil
        controller.bringToFront()
    }

    private func close(_ id: Int) {
        guard let window = window(id) else { return }
        windows.removeAll { $0 === window }
        sizes[id] = nil
        window.controller?.close()
    }

    /// Everything in tmux goes on, and its tabs close.
    func detach() {
        guard !hasEnded else { return }
        isDetaching = true
        control.send("detach-client")
        // A lost connection answers nothing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, !hasEnded else { return }
            control.abort()
            ended("")
        }
    }

    /// The terminal it runs in is gone.
    func ended(_ reason: String) {
        guard !hasEnded else { return }
        hasEnded = true
        let hadKeys = windows.contains { $0.controller?.window?.isKeyWindow == true }, all = windows
        windows = []
        for window in all { window.controller?.close() }
        onEnd?()
        if hadKeys || all.isEmpty { home?.bringToFront() }
        speaker.say(isDetaching ? "Detached from tmux" : reason.isEmpty ? "tmux has ended" : "tmux has ended: \(reason)", interrupting: false)
    }

    // MARK: What the tabs ask for

    /// A new tab beside this one, in the folder of its active pane.
    func openWindow(after window: Int) {
        ask(["new-window -a -t @\(window) -c '#{pane_current_path}' -P -F '#{window_id}'\(shell)"]) { [weak self] blocks, problem in
            guard let self, !hasEnded else { return }
            guard let id = text(blocks).flatMap({ TmuxControl.id($0, "@") }) else { return speaker.say("tmux: \(problem)", interrupting: false) }
            wantedWindow = id
            showWanted()
        }
    }

    func split(_ pane: Int, isRow: Bool) {
        ask(["split-window \(isRow ? "-h" : "-v") -t %\(pane) -c '#{pane_current_path}' -P -F '#{pane_id}'\(shell)"]) { [weak self] blocks, problem in
            guard let self, !hasEnded else { return }
            guard let id = text(blocks).flatMap({ TmuxControl.id($0, "%") }) else { return speaker.say("tmux: \(problem)", interrupting: false) }
            wantedPane = id
            for window in windows where window.controller?.showWantedPane(id) == true { wantedPane = nil }
        }
    }

    func foundWantedPane() { wantedPane = nil }

    func select(window: Int) { if isOpen { control.send("select-window -t @\(window)") } }
    func select(pane: Int) { if isOpen { control.send("select-pane -t %\(pane)") } }
    func close(pane: Int) { order("kill-pane -t %\(pane)") }
    func close(window: Int) { order("kill-window -t @\(window)") }
    /// The first one is tmux's current window afterwards; it is the tab that has the keys.
    func swap(window: Int, with other: Int) {
        guard let a = windows.firstIndex(where: { $0.id == window }), let b = windows.firstIndex(where: { $0.id == other }) else { return }
        windows.swapAt(a, b)
        order("swap-window -d -s @\(window) -t @\(other)")
        select(window: window)
    }
    func zoom(_ pane: Int) { order("resize-pane -Z -t %\(pane)") }
    /// `by` cells, or to a size.
    func resize(_ pane: Int, isRow: Bool, by delta: Int) { order("resize-pane -t %\(pane) \(isRow ? delta < 0 ? "-L" : "-R" : delta < 0 ? "-U" : "-D") \(abs(delta))") }
    func resize(_ pane: Int, isRow: Bool, to size: Int) { control.send("resize-pane -t %\(pane) \(isRow ? "-x" : "-y") \(max(1, size))") }

    /// The room a tab has. tmux answers with a layout for it.
    func setSize(of window: Int, columns: Int, rows: Int) {
        guard isOpen || self.window(window) != nil, sizes[window].map({ $0 != (columns, rows) }) ?? true else { return }
        sizes[window] = (columns, rows)
        guard hasOwnSizes else { return control.send("refresh-client -C \(columns),\(rows)") }
        control.send("refresh-client -C @\(window):\(columns)x\(rows)")
    }
}
