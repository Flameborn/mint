import AppKit
import MintCore
import MintReader
import MintSpeech
import MintTerminal

public typealias MintCommands = CommandRegistry<TerminalWindowController>

/// A terminal window with one or more shells, each in a pane. Commands work on the active pane,
/// which `session` and `terminal` stand for. Tabs are macOS window tabs, so VoiceOver and the Window menu
/// handle them like in other apps.
@MainActor
public final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    var session: TerminalSession { active.session }
    var terminal: TerminalView { active.terminal }
    /// In no order; `tree` has it.
    private(set) var panes: [TerminalPane]
    private(set) var active: TerminalPane
    private var tree: PaneTree<ObjectIdentifier>
    private var showsOnlyActive = false
    private let container = PaneContainer()
    private let speaker: Speaker
    private let sounds: SoundPlayer
    private let version: String
    /// How a shell for another pane starts, in a folder; set by the app.
    public var makeLaunch: ((_ folder: String?) -> ShellLaunch)?
    private let commands: MintCommands
    private let settings: SettingsStore
    private var lastCommand: (id: CommandID, time: TimeInterval)?
    /// Commands that are not about this window (`BuiltinCommands.appCommands`); set by the app.
    public var runInApp: ((CommandID) -> Void)?
    /// The window of `QuickTerminal`: on the screen in use, without tabs, with a title that says so.
    public var isQuick = false {
        didSet {
            window?.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window?.tabbingMode = .disallowed
            showTitle()
        }
    }
    /// Opens another window; set by the app.
    public var openWindow: ((_ folder: String?, _ asTabOf: NSWindow?, _ command: String?) -> Void)?
    private let home: URL
    private let plugins: PluginCenter?
    /// All panes of the window have it.
    public let profile: UUID?
    /// Opens a profile, as a tab of the window or in a window of its own; set by the app.
    public var openProfile: ((UUID, _ asTabOf: NSWindow?) -> Void)?
    /// The settings as they are in this window.
    private var effective: MintSettings { settings.value.applying(settings.value.profile(profile)) }
    public var showSettings: (() -> Void)?
    public var onClose: ((TerminalWindowController) -> Void)?

    /// The window of tmux that this one shows.
    let tmux: (session: TmuxSession, window: TmuxSession.Window)?
    /// Takes over a tab that was made here for a window of tmux, beside another; set by the app.
    public var adoptTab: ((TerminalWindowController, _ after: NSWindow?) -> Void)?
    public var isTmux: Bool { tmux != nil }
    /// Its first layout is there.
    private var hasLayout = false
    private var sizeTimer: Timer?
    /// The edge of a pane was moved by a key, which is answered with the new size.
    private var saysSize: (isRow: Bool, time: Date)?

    public convenience init(settings: SettingsStore, commands: MintCommands, speaker: Speaker, sounds: SoundPlayer, launch: ShellLaunch, version: String, plugins: PluginCenter? = nil, profile: UUID? = nil) throws {
        let pane = Self.pane(launch.executable, settings.value.applying(settings.value.profile(profile)), speaker, sounds, version)
        self.init(settings: settings, commands: commands, speaker: speaker, sounds: sounds, pane: pane, home: launch.environment["HOME"].map { URL(fileURLWithPath: $0) }, version: version, plugins: plugins, profile: profile, tmux: nil)
        try session.start(launch, columns: terminal.columns, rows: terminal.rows)
    }

    /// A tab for a window of tmux; the panes come with its layout.
    convenience init(_ session: TmuxSession, _ window: TmuxSession.Window, like other: TerminalWindowController) {
        self.init(settings: other.settings, commands: other.commands, speaker: other.speaker, sounds: other.sounds, pane: Self.pane("", other.effective, other.speaker, other.sounds, other.version),
                  home: other.home, version: other.version, plugins: other.plugins, profile: other.profile, tmux: (session, window))
        if let frame = other.window?.frame { self.window?.setFrame(frame, display: false) }
    }

    private init(settings: SettingsStore, commands: MintCommands, speaker: Speaker, sounds: SoundPlayer, pane: TerminalPane, home: URL?, version: String, plugins: PluginCenter?, profile: UUID?,
                 tmux: (session: TmuxSession, window: TmuxSession.Window)?) {
        self.tmux = tmux
        self.settings = settings
        self.profile = profile
        self.plugins = plugins
        self.commands = commands
        self.home = home ?? FileManager.default.homeDirectoryForCurrentUser
        self.speaker = speaker
        self.sounds = sounds
        self.version = version
        panes = [pane]
        active = pane
        tree = .pane(ObjectIdentifier(pane))
        let window = NSWindow(contentRect: pane.terminal.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Mint"
        window.tabbingIdentifier = "terminal"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 200, height: 100)
        super.init(window: window)
        container.frame = pane.terminal.frame
        window.contentView = container
        container.onMove = { [weak self] tree, divider, distance in
            guard let self else { return }
            if tmux != nil { return moveInTmux(divider, distance) }
            self.tree = tree
            layOut()
        }
        container.onResize = { [weak self] in self?.askTmuxForSize() }
        connect(pane)
        layOut()
        showTitle()
        window.initialFirstResponder = terminal
        window.delegate = self
        window.center()
    }

    private static func pane(_ shell: String, _ settings: MintSettings, _ speaker: Speaker, _ sounds: SoundPlayer, _ version: String) -> TerminalPane {
        let session = TerminalSession(settings: settings, speaker: speaker, sounds: sounds, columns: 80, rows: 24, version: version, shell: shell)
        return TerminalPane(session: session, terminal: TerminalView(session: session, settings: settings))
    }

    private func connect(_ pane: TerminalPane) {
        pane.session.delegate = self
        pane.session.plugins = plugins
        pane.terminal.runCommand = { [weak self] in self?.run($0) ?? false }
        pane.terminal.isReviewKey = { [commands] in commands.command(for: $0, reviewing: false) != nil }
        pane.terminal.onFocus = { [weak self, weak pane] in
            guard let self, let pane, pane !== active, panes.contains(where: { $0 === pane }) else { return }
            active = pane
            layOut()
            showTitle()
            tellTmuxOfPane()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func applySettings() {
        // The voice is that of the window in front.
        if window?.isKeyWindow == true { speaker.apply(effective) }
        if !session.hasEnded { showTitle() }
        for pane in panes {
            pane.session.apply(effective)
            pane.terminal.apply(effective)
        }
        askTmuxForSize()
    }

    /// For UI tests: what Mint said, readable next to the terminal's text.
    public func showSpoken(_ log: String) { for pane in panes { pane.terminal.spokenLog = log } }

    // MARK: Commands

    private func run(_ chord: KeyChord) -> Bool {
        guard let command = commands.command(for: chord, reviewing: terminal.isReviewing) else { return false }
        run(command)
        return true
    }

    public func run(_ command: MintCommands.Command) {
        let now = ProcessInfo.processInfo.systemUptime
        isRepeated = lastCommand.map { $0.id == command.id && now - $0.time < 0.5 } ?? false
        // A third press starts over.
        lastCommand = isRepeated ? nil : (command.id, now)
        command.run(self)
    }

    /// The command was run twice quickly: some then say more (spelling, phonetic letters).
    private(set) var isRepeated = false

    /// The answer to a command, after a move of the review cursor also on the screen.
    func answer(_ text: String) {
        // The short words for an edge have a sound of their own, if the user wants one.
        if ["Top", "Bottom", "Start", "End"].contains(where: { text == $0 || text.hasPrefix($0 + ", ") }) { session.feedback(.edge) }
        session.speaker.say(text, .keys)
        terminal.showReviewCursor()
    }

    var isReviewing: Bool {
        get { terminal.isReviewing }
        set { terminal.isReviewing = newValue }
    }

    var settingsValue: MintSettings {
        get { settings.value }
        set { settings.value = newValue }
    }

    /// Files copied or dragged in Basil or the Finder, as arguments of a command.
    static func fileNames(_ pasteboard: NSPasteboard) -> String {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { ShellQuoting.escape($0.path(percentEncoded: false)) + " " }.joined()
    }

    func paste() {
        let files = Self.fileNames(NSPasteboard.general)
        if !files.isEmpty { return session.paste(files) }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return session.speaker.say("The clipboard has no text") }
        // Programs that ask for bracketed paste get the text without running it.
        if settings.value.warnsOnUnsafePaste, !session.engine.usesBracketedPaste, !TerminalEngine.isSafeToPaste(text), let window {
            let alert = NSAlert()
            let count = text.split(whereSeparator: \.isNewline).count
            alert.messageText = "Paste text that can run commands?"
            alert.informativeText = "The clipboard has \(count) line\(count == 1 ? "" : "s"), and what is running now would take each line end as Return."
            alert.addButton(withTitle: "Paste")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [session] in if $0 == .alertFirstButtonReturn { session.paste(text) } }
            return
        }
        session.paste(text)
    }

    /// Opened to run a script that another app handed over: typed at the first prompt, like Terminal does.
    public func runAtStart(script: String) { session.firstCommand = ShellQuoting.escape(script) }

    public func runAtStart(command: String) { session.firstCommand = command }

    func showFolderInBasil() {
        guard let folder = session.localFolder else { return session.speaker.say("The shell's folder is not known") }
        Basil.show(folder) { [weak self] in self?.session.speaker.say($0) }
    }

    // MARK: Servers

    func showServers() {
        let hosts = BasilServers.merged(SSHHosts.user(home: home), Basil.servers(home: home))
        guard !hosts.isEmpty else { return askServer() }
        ListPanel.show("Servers", hosts.map(\.title), over: window, actions: [
            .init(title: "Connect") { [weak self] in self?.connect(hosts[$0].arguments) },
            .init(title: "Connect Here", run: inThisPane { $0.connect(hosts[$1].arguments, here: true) }),
            .init(title: "Connect with tmux") { [weak self] in self?.connect(Self.withTmux(hosts[$0].arguments)) },
            .init(title: "Another Server...") { [weak self] _ in self?.askServer() },
        ])
    }

    /// Whatever the login shell there is, it only has to know plain quotes. It is asked for tmux as a
    /// login shell, because only then it knows where programs are.
    static func withTmux(_ arguments: [String]) -> [String] {
        [arguments[0], "-t"] + arguments.dropFirst() + ["exec sh -c 'exec \"${SHELL:-/bin/sh}\" -lc \"\(TmuxSession.command)\"'"]
    }

    private func askServer() {
        TextPrompt.ask("Connect to which server?", "A name, user@name or user@name:port. The hosts in .ssh/config and the SFTP connections of Basil are listed here when there are any.",
                       button: "Connect", over: window) { [weak self] text in
            guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            self?.connect(text)
        }
    }

    func connect(_ server: String, here: Bool = false) {
        guard let arguments = SSHHosts.arguments(server) else { return session.speaker.say("That is not a server's name") }
        connect(arguments, here: here)
    }

    /// Runs ssh in a new tab, or at this prompt.
    func connect(_ arguments: [String], here: Bool = false) {
        let command = arguments.map(ShellQuoting.escape).joined(separator: " ")
        if here { if let problem = session.run(command) { session.speaker.say(problem) } } else { openWindow?(nil, window, command) }
    }

    // MARK: Lists

    func showLinks() {
        let links = session.links()
        guard !links.isEmpty else { return session.speaker.say("No links") }
        ListPanel.show("Links", links.map(\.title), over: window, actions: [
            .init(title: "Open") { [weak self] in self?.session.speaker.say(LinkOpener.open(links[$0])) },
            .init(title: "Copy") { [weak self] in self?.copy(LinkOpener.copyText(links[$0]), "Copied") },
            .init(title: "Go To", run: inThisPane { $0.answer($0.session.review.move(toLink: links[$1])) }),
        ])
    }

    func showHistory() {
        let history = Array(session.history.reversed()), text = session.spokenText
        guard !history.isEmpty else { return session.speaker.say("No command has finished yet") }
        ListPanel.show("Commands of This Pane", history.map {
            "\($0.command), \($0.status.map { "exit status \($0)" } ?? "no exit status"), \(TerminalSession.duration($0.seconds))"
        }, over: window, actions: [
            .init(title: "Go To", run: inThisPane { $0.answer($0.session.review.moveToCommand(fromEnd: $1 + 1)) }),
            .init(title: "Read Output", run: inThisPane {
                let session = $0.session
                _ = session.review.moveToCommand(fromEnd: $1 + 1)
                let lines = session.review.outputOfCommand().map(text.line).filter { !$0.isEmpty }
                session.speaker.say(lines: lines.isEmpty ? ["No output"] : lines, interrupting: true)
            }),
            .init(title: "Copy Output", run: inThisPane {
                _ = $0.session.review.moveToCommand(fromEnd: $1 + 1)
                $0.copy($0.session.review.outputOfCommand().joined(separator: "\n"), "Copied")
            }),
            .init(title: "Run Again", run: inThisPane {
                if let problem = $0.session.run(history[$1].command) { $0.session.speaker.say(problem) }
            }),
        ])
    }

    /// Everything Mint can do, by name.
    func showPalette() {
        let all = commands.allCommands.filter { $0.id != "commands.show" }
        ListPanel.show("Commands", all.map { command in
            let keys = (commands.chords(for: command.id, layer: .always).map(\.description)
                + commands.chords(for: command.id, layer: .everywhere).map { "\($0) in every app" }).joined(separator: " or ")
            return keys.isEmpty ? command.title : "\(command.title), \(keys)"
        }, over: window, filterFirst: true, actions: [.init(title: "Run", run: inThisPane { $0.run(all[$1]) })])
    }

    // MARK: Searching

    private var searchText = ""

    func search() {
        TextPrompt.ask("Search the scrollback", text: searchText, button: "Search", over: window) { [weak self] text in
            guard let self, let text, !text.isEmpty else { return }
            searchText = text
            searchNext(-1)
        }
    }

    func searchNext(_ delta: Int) {
        guard !searchText.isEmpty else { return search() }
        answer(session.review.search(searchText, delta))
    }

    func watchText() {
        TextPrompt.ask("Tell you when what is printed?", "The next line with this text is read, also while you are elsewhere. Empty ends watching.",
                       button: "Watch", over: window) { [session] text in
            guard let text else { return }
            session.speaker.say(session.watchText(text))
        }
    }

    func copy(_ text: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        session.speaker.say(what)
    }

    // MARK: Panes

    /// For what happens after a list, a menu or a server's answer: it belongs to the pane it was
    /// asked for in, which becomes active again. Nothing happens when that is gone.
    func inThisPane<Value>(_ run: @escaping @MainActor (TerminalWindowController, Value) -> Void) -> @MainActor (Value) -> Void {
        { [weak self, weak pane = active] value in
            guard let self, let pane, panes.contains(where: { $0 === pane }) else { return }
            if pane !== active { focus(pane) }
            run(self, value)
        }
    }

    private var ordered: [TerminalPane] { tree.panes.compactMap(pane) }
    private func pane(_ id: ObjectIdentifier) -> TerminalPane? { panes.first { ObjectIdentifier($0) == id } }

    private func layOut() {
        let all = ordered
        for (index, pane) in all.enumerated() { pane.terminal.place = all.count == 1 ? nil : { [weak pane] in "pane \(index + 1) of \(all.count), \(pane?.name ?? "")" } }
        container.show(tree, Dictionary(uniqueKeysWithValues: panes.map { (ObjectIdentifier($0), $0.terminal) }), active: ObjectIdentifier(active), onlyActive: showsOnlyActive)
    }

    private func focus(_ pane: TerminalPane) {
        active = pane
        // Before the focus: a view that is hidden cannot have it.
        layOut()
        window?.makeFirstResponder(pane.terminal)
        showTitle()
        tellTmuxOfPane()
    }

    /// VoiceOver reads the pane's label as the focus moves there; Mint would say the same twice.
    private func sayPane(_ before: String = "") {
        let text = [before, panes.count == 1 ? active.name : active.terminal.place?() ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        if NSWorkspace.shared.isVoiceOverEnabled, speaker.recorder == nil { speaker.stop() } else { speaker.say(text.prefix(1).uppercased() + text.dropFirst(), .keys) }
    }

    /// Opens a pane to the right of this one or below it, in the same folder.
    func split(isRow: Bool) {
        if let tmux, let pane = tmuxPane(active) { return tmux.session.split(pane, isRow: isRow) }
        guard let launch = makeLaunch?(session.localFolder) else { return }
        // Room for a few words and lines in both.
        guard isRow ? terminal.columns >= 24 : terminal.rows >= 7 else { return speaker.say("Not enough room") }
        let new = Self.pane(launch.executable, effective, speaker, sounds, version), before = tree
        showsOnlyActive = false
        connect(new)
        panes.append(new)
        tree.split(ObjectIdentifier(active), isRow: isRow, new: ObjectIdentifier(new))
        layOut()
        do { try new.session.start(launch, columns: new.terminal.columns, rows: new.terminal.rows) } catch {
            panes.removeAll { $0 === new }
            tree = before
            layOut()
            return speaker.say("The shell could not be started")
        }
        focus(new)
        sayPane()
    }

    func goToPane(_ direction: PaneTree<ObjectIdentifier>.Direction) {
        guard panes.count > 1 else { return speaker.say("Only one pane", .keys) }
        guard let next = tree.neighbor(of: ObjectIdentifier(active), direction).flatMap(pane) else { return speaker.say("No pane there", .keys) }
        focus(next)
        sayPane()
    }

    func goToPane(by delta: Int) {
        let all = ordered
        guard all.count > 1, let index = all.firstIndex(where: { $0 === active }) else { return speaker.say("Only one pane", .keys) }
        focus(all[(index + delta + all.count) % all.count])
        sayPane()
    }

    func showPanes() {
        let all = ordered
        guard all.count > 1 else { return speaker.say("Only one pane") }
        ListPanel.show("Panes", all.map { "\($0.name), \($0.terminal.columns) columns, \($0.terminal.rows) lines" + ($0 === active ? ", active" : "") }, over: window, actions: [
            .init(title: "Go To") { [weak self] row in
                guard let self, panes.contains(where: { $0 === all[row] }) else { return }
                focus(all[row])
                sayPane()
            },
        ])
    }

    /// Moves the line on the right of the pane, or on its left when it is the last; the same below and above.
    func movePaneEdge(isRow: Bool, _ delta: Double) {
        guard !showsOnlyActive, let divider = tree.divider(of: ObjectIdentifier(active), isRow: isRow) else { return speaker.say("Nothing to move there", .keys) }
        if let tmux, let pane = tmuxPane(active), let size = tmux.window.layout {
            saysSize = (isRow, Date())
            let cells = max(1, Int((Double(isRow ? size.columns : size.rows) * abs(delta)).rounded()))
            return tmux.session.resize(pane, isRow: isRow, by: delta < 0 ? -cells : cells)
        }
        tree.move(divider.path, divider.index, by: delta)
        layOut()
        speaker.say(isRow ? "\(terminal.columns) columns" : "\(terminal.rows) lines", .keys)
    }

    func toggleOnlyPane() {
        guard panes.count > 1 else { return speaker.say("Only one pane") }
        if let tmux, let pane = tmuxPane(active) {
            speaker.say(showsOnlyActive ? "All panes" : "Only this pane")
            return tmux.session.zoom(pane)
        }
        showsOnlyActive.toggle()
        layOut()
        speaker.say(showsOnlyActive ? "Only this pane" : "All panes")
    }

    /// The pane, or the tab when it has no other.
    func closePane() {
        guard panes.count > 1 else { window?.performClose(nil); return }
        let pane = active
        if let tmux, let id = tmuxPane(pane) {
            guard let program = pane.session.foregroundProgram, let window else { return tmux.session.close(pane: id) }
            return askToClose([program], "Closing the pane ends it, also in tmux.", over: window) { tmux.session.close(pane: id) }
        }
        guard !pane.session.hasEnded, let program = pane.session.foregroundProgram, let window else { return remove(pane) }
        askToClose([program], "Closing the pane ends it.", over: window) { [weak self] in self?.remove(pane) }
    }

    private func remove(_ pane: TerminalPane) {
        guard let index = ordered.firstIndex(where: { $0 === pane }), let rest = tree.removing(ObjectIdentifier(pane)) else { return }
        let wasActive = pane === active
        tree = rest
        panes.removeAll { $0 === pane }
        showsOnlyActive = showsOnlyActive && !wasActive
        // First the focus: the view that has it is about to go.
        if wasActive {
            focus(ordered[min(index, panes.count - 1)])
            sayPane("Closed")
        } else {
            layOut()
        }
        pane.session.isActive = false
        pane.session.close()
    }

    private func askToClose(_ programs: [String], _ detail: String, over window: NSWindow, _ close: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = programs.count == 1 ? "Close while \(programs[0]) is running?" : "Close while \(programs.count) programs are running?"
        alert.informativeText = programs.count == 1 ? detail : "Closing the window ends them: \(programs.joined(separator: ", "))."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { close() } }
    }

    /// The panes with their folders, to open them the next time; an empty name is one that is not known.
    public var layout: PaneTree<String> { tree.map { pane($0)?.session.localFolder ?? "" } }

    /// Opens the other panes of a saved layout; the first is there already.
    public func restore(_ layout: PaneTree<String>) {
        guard panes.count == 1, let makeLaunch, (2...50).contains(layout.panes.count) else { return }
        var isFirst = true
        var starts: [(TerminalPane, ShellLaunch)] = []
        tree = layout.map { folder in
            if isFirst {
                isFirst = false
                return ObjectIdentifier(active)
            }
            let launch = makeLaunch(folder.isEmpty ? nil : folder), pane = Self.pane(launch.executable, effective, speaker, sounds, version)
            connect(pane)
            panes.append(pane)
            starts.append((pane, launch))
            return ObjectIdentifier(pane)
        }
        layOut()
        for (pane, launch) in starts {
            do { try pane.session.start(launch, columns: pane.terminal.columns, rows: pane.terminal.rows) } catch { remove(pane) }
        }
    }

    // MARK: tmux

    func tmuxPane(_ pane: TerminalPane) -> Int? { pane.session.tmuxPane?.id }
    private func pane(tmux id: Int) -> TerminalPane? { panes.first { tmuxPane($0) == id } }
    private var room: TmuxRoom { TmuxRoom(cell: terminal.cell, margins: TerminalView.margins, gap: PaneContainer.gap) }

    /// The columns and lines that a window of tmux can have here.
    func roomForTmux(_ layout: TmuxLayout?) -> (columns: Int, rows: Int) {
        var size = container.bounds.size
        if let layout, layout.panes.count > 1 { size = CGSize(width: size.width - 2 * PaneContainer.edge, height: size.height - 2 * PaneContainer.edge) }
        return room.size(layout, in: size)
    }

    /// Not for each step while the window's edge is dragged.
    private func askTmuxForSize() {
        guard tmux != nil, hasLayout, sizeTimer?.isValid != true else { return }
        sizeTimer = .scheduledTimer(withTimeInterval: 0.05, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let tmux = self.tmux else { return }
                let size = self.roomForTmux(tmux.window.layout)
                tmux.session.setSize(of: tmux.window.id, columns: size.columns, rows: size.rows)
            }
        }
    }

    private func tellTmuxOfPane() { if hasLayout, let tmux, let id = tmuxPane(active) { tmux.session.select(pane: id) } }

    func tmuxChanged() { showTitle() }

    /// A tab for a window of tmux, not in front yet.
    func openTmuxTab(_ session: TmuxSession, _ window: TmuxSession.Window, after: NSWindow?) -> TerminalWindowController {
        let new = TerminalWindowController(session, window, like: self)
        adoptTab?(new, after ?? self.window)
        return new
    }

    /// Off in tests, which must not take the keys from the user.
    static var showsWindows = true
    func bringToFront() { if Self.showsWindows { window?.makeKeyAndOrderFront(nil) } }

    /// Opened with a key, so it gets the keys as soon as it is there.
    func showWantedPane(_ id: Int) -> Bool {
        guard let pane = pane(tmux: id) else { return false }
        focus(pane)
        sayPane()
        return true
    }

    /// The panes as tmux has them now.
    func show(_ layout: TmuxLayout, shown: TmuxLayout, isZoomed: Bool, active wanted: Int? = nil) {
        guard let tmux else { return }
        let ids = layout.panes.map(\.id), sizes = Dictionary((layout.panes + (isZoomed ? shown.panes : [])).map { ($0.id, ($0.columns, $0.rows)) }) { $1 }
        let before = ordered, activeBefore = active
        for (index, id) in ids.enumerated() where pane(tmux: id) == nil {
            // The first one takes the pane that the window was made with.
            let new = !hasLayout && index == 0 ? active : Self.pane("", effective, speaker, sounds, version)
            if new !== active || hasLayout {
                connect(new)
                panes.append(new)
            }
            let size = sizes[id] ?? (80, 24)
            new.session.attach(id, of: tmux.session.control, columns: size.0, rows: size.1, isOld: !tmux.session.isOpen, remote: tmux.session.isRemote ? tmux.session : nil)
        }
        let gone = panes.filter { pane in !ids.contains { $0 == tmuxPane(pane) } }
        panes.removeAll { pane in gone.contains { $0 === pane } }
        tree = room.tree(layout) { id in ObjectIdentifier(pane(tmux: id)!) }
        showsOnlyActive = isZoomed && ids.count > 1
        if isZoomed, let only = shown.panes.first.flatMap({ pane(tmux: $0.id) }) { active = only }
        if let first = wanted.flatMap(pane(tmux:)), !hasLayout { active = first }
        for pane in panes { if let size = tmuxPane(pane).flatMap({ sizes[$0] }), pane.terminal.columns != size.0 || pane.terminal.rows != size.1 || !pane.terminal.hasFixedGrid { pane.terminal.setGrid(columns: size.0, rows: size.1) } }
        hasLayout = true
        if gone.contains(where: { $0 === active }) {
            focus(ordered[min(before.firstIndex { $0 === active } ?? 0, panes.count - 1)])
            if window?.isKeyWindow == true { sayPane("Closed") }
        } else {
            layOut()
            if active !== activeBefore { window?.makeFirstResponder(active.terminal) }
        }
        for pane in gone {
            pane.session.isActive = false
            pane.session.close()
        }
        if let id = tmux.session.wantedPane, showWantedPane(id) { tmux.session.foundWantedPane() }
        if let says = saysSize {
            saysSize = nil
            if Date().timeIntervalSince(says.time) < 2 { speaker.say(says.isRow ? "\(terminal.columns) columns" : "\(terminal.rows) lines", .keys) }
        }
        showTitle()
        askTmuxForSize()
    }

    /// The pane before the line gets a new size; tmux gives the rest to the one behind it.
    private func moveInTmux(_ divider: PaneTree<ObjectIdentifier>.Divider, _ distance: Double) {
        guard let tmux, var layout = tmux.window.layout else { return }
        for index in divider.path {
            guard case .group(_, let parts) = layout.shape, parts.indices.contains(index) else { return }
            layout = parts[index]
        }
        guard case .group(_, let parts) = layout.shape, parts.indices.contains(divider.index) else { return }
        var part = parts[divider.index]
        while case .group(let isRow, let inner) = part.shape { part = isRow == divider.isRow ? inner.last! : inner[0] }
        guard case .pane(let id) = part.shape else { return }
        let cells = Int((distance / (divider.isRow ? terminal.cell.width : terminal.cell.height)).rounded())
        if cells != 0 { tmux.session.resize(id, isRow: divider.isRow, to: (divider.isRow ? part.columns : part.rows) + cells) }
    }

    func newTab() {
        if let tmux { return tmux.session.openWindow(after: tmux.window.id) }
        openWindow?(session.localFolder, window, nil)
    }

    /// At this prompt, on this Mac or on the server.
    func startTmux() {
        if tmux != nil || session.tmux != nil { return speaker.say("This is tmux already") }
        if let problem = session.run(TmuxSession.command) { speaker.say(problem) }
    }

    func detachFromTmux() {
        guard let tmux = tmux?.session ?? session.tmux else { return speaker.say("This is not tmux") }
        tmux.detach()
    }

    private func askToCloseTmux(over window: NSWindow) {
        guard let tmux, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Close this tmux window?"
        alert.informativeText = "Closing it ends what runs in it. Detaching closes all tabs of this tmux session, and everything goes on in tmux."
        alert.addButton(withTitle: "Detach")
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) {
            if $0 == .alertFirstButtonReturn { tmux.session.detach() } else if $0 == .alertSecondButtonReturn { tmux.session.close(window: tmux.window.id) }
        }
    }

    // MARK: Tabs

    private var tabs: [NSWindow] { window.map { $0.tabGroup?.windows ?? [$0] } ?? [] }
    /// The window that had the keys last, to tell a change of tabs from one of windows.
    private static weak var lastKeyWindow: NSWindow?

    /// By its place, from 1; nil is the last.
    func goToTab(_ number: Int?) {
        let tabs = tabs
        guard let target = number.map({ tabs.indices.contains($0 - 1) ? tabs[$0 - 1] : nil }) ?? tabs.last else {
            return speaker.say("No tab \(number ?? 0)", .keys)
        }
        // The new tab says its title itself, however it was reached.
        if target === window { sayTab() } else { target.makeKeyAndOrderFront(nil) }
    }

    /// One place to the left (-1) or right (1). The tab beside it moves to its other side, so this one
    /// keeps the keys and VoiceOver's focus.
    func moveTab(by delta: Int) {
        guard let window, let group = window.tabGroup, group.windows.count > 1, let index = group.windows.firstIndex(of: window) else {
            return speaker.say("Only one tab", .keys)
        }
        guard group.windows.indices.contains(index + delta) else {
            session.feedback(.edge)
            return speaker.say(delta < 0 ? "Start" : "End", .keys)
        }
        let other = group.windows[index + delta]
        group.removeWindow(other)
        group.insertWindow(other, at: index)
        if let tmux, let beside = (other.windowController as? TerminalWindowController)?.tmux, beside.session === tmux.session {
            tmux.session.swap(window: tmux.window.id, with: beside.window.id)
        }
        speaker.say(tabPlace, .keys)
    }

    private var tabPlace: String { "Tab \((tabs.firstIndex { $0 === window } ?? 0) + 1) of \(tabs.count)" }

    /// The title its shell or program set, else its place.
    var tabName: String {
        let title = [tmux?.window.name ?? settings.value.profile(profile)?.title ?? "", session.title.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }.joined(separator: ", ")
        if !title.isEmpty { return SpokenText(effective).line(title) }
        return tabPlace
    }

    private func sayTab() { speaker.say(tabName, .keys) }

    // MARK: Window

    public func windowDidBecomeKey(_ notification: Notification) {
        speaker.apply(effective)
        if let tmux { tmux.session.select(window: tmux.window.id) }
        terminal.focusChanged(window?.firstResponder === terminal)
        if let last = Self.lastKeyWindow, last !== window, tabs.contains(where: { $0 === last }) { sayTab() }
        Self.lastKeyWindow = window
    }

    public func windowDidResignKey(_ notification: Notification) {
        terminal.focusChanged(false)
        session.speaker.stop()
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        if tmux != nil, hasLayout {
            askToCloseTmux(over: sender)
            return false
        }
        let programs = runningPrograms
        guard !programs.isEmpty else { return true }
        askToClose(programs, "Closing the window ends it.", over: sender) { [weak self] in self?.close() }
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        sizeTimer?.invalidate()
        for pane in panes {
            pane.session.isActive = false
            pane.session.close()
        }
        onClose?(self)
    }

    /// What would end with the window; what runs in tmux goes on.
    public var runningPrograms: [String] { tmux != nil ? [] : ordered.compactMap { $0.session.hasEnded || $0.session.tmux != nil ? nil : $0.session.foregroundProgram } }

    private func showTitle() {
        let name = tmux?.window.name ?? (isQuick ? "Quick Terminal" : settings.value.profile(profile)?.title ?? "")
        let title = [name, session.title].filter { !$0.isEmpty }.joined(separator: ", ")
        window?.title = title.isEmpty ? "Mint" : title
    }
}

extension TerminalWindowController: TerminalSessionDelegate {
    func sessionScreenChanged(_ session: TerminalSession) { panes.first { $0.session === session }?.terminal.screenChanged() }

    func sessionTitleChanged(_ session: TerminalSession) { if session === self.session { showTitle() } }

    func session(_ session: TerminalSession, asksToType text: String, because line: String) {
        // One question at a time, however often the line comes.
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Type \"\(text)\" and Return?"
        alert.informativeText = "A trigger matched this line\(panes.count == 1 ? "" : " in " + (panes.first { $0.session === session }?.terminal.place?() ?? "")): \(line)"
        alert.addButton(withTitle: "Type")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { session.type(text) } }
    }

    func session(_ session: TerminalSession, startsTmux control: TmuxControl) -> TmuxSession? {
        adoptTab == nil ? nil : TmuxSession(control: control, home: self, speaker: speaker, isRemote: session.foregroundProgram != "tmux", usesScripts: effective.setsUpServers)
    }

    func session(_ session: TerminalSession, endedWithStatus status: Int, after seconds: TimeInterval) {
        // A shell that ends at once did not start properly: keep what it printed.
        if seconds < 1, status != 0 {
            session.speaker.say("The shell ended with status \(status)", interrupting: false)
            if session === self.session { window?.title = "Shell ended with status \(status)" }
        } else if panes.count > 1 {
            if let pane = panes.first(where: { $0.session === session }) { remove(pane) }
        } else {
            close()
        }
    }
}
