import AppKit
import MintCore
import MintReader
import MintSpeech
import MintTerminal

public typealias MintCommands = CommandRegistry<TerminalWindowController>

/// A terminal window with one shell. Tabs are macOS window tabs, so VoiceOver and the Window menu
/// handle them like in other apps.
@MainActor
public final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    let session: TerminalSession
    let terminal: TerminalView
    private let commands: MintCommands
    private let settings: SettingsStore
    private var lastCommand: (id: CommandID, time: TimeInterval)?
    /// Opens another window; set by the app.
    public var openWindow: ((_ folder: String?, _ asTabOf: NSWindow?, _ command: String?) -> Void)?
    private let home: URL
    public var showSettings: (() -> Void)?
    public var onClose: ((TerminalWindowController) -> Void)?

    public init(settings: SettingsStore, commands: MintCommands, speaker: Speaker, sounds: SoundPlayer, launch: ShellLaunch, version: String) throws {
        self.settings = settings
        self.commands = commands
        home = launch.environment["HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        session = TerminalSession(settings: settings.value, speaker: speaker, sounds: sounds, columns: 80, rows: 24, version: version, shell: launch.executable)
        terminal = TerminalView(session: session, settings: settings.value)
        let window = NSWindow(contentRect: terminal.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Mint"
        window.tabbingIdentifier = "terminal"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 200, height: 100)
        super.init(window: window)
        window.contentView = terminal
        window.initialFirstResponder = terminal
        window.delegate = self
        window.center()
        session.delegate = self
        terminal.runCommand = { [weak self] in self?.run($0) ?? false }
        terminal.isReviewKey = { [commands] in commands.command(for: $0, reviewing: false) != nil }
        try session.start(launch, columns: terminal.columns, rows: terminal.rows)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func applySettings() {
        session.apply(settings.value)
        terminal.apply(settings.value)
    }

    /// For UI tests: what Mint said, readable next to the terminal's text.
    public func showSpoken(_ log: String) { terminal.spokenLog = log }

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
            alert.beginSheetModal(for: window) { [weak self] in if $0 == .alertFirstButtonReturn { self?.session.paste(text) } }
            return
        }
        session.paste(text)
    }

    /// Opened to run a script that another app handed over: typed at the first prompt, like Terminal does.
    public func runAtStart(script: String) { session.firstCommand = ShellQuoting.escape(script) }

    public func runAtStart(command: String) { session.firstCommand = command }

    /// Where the shell is, to open a window there the next time.
    public var folder: String? { session.localFolder }

    func showFolderInBasil() {
        guard let folder = session.localFolder else { return session.speaker.say("The shell's folder is not known") }
        Basil.show(folder) { [weak self] in self?.session.speaker.say($0) }
    }

    // MARK: Servers

    func showServers() {
        let hosts = SSHHosts.user(home: home)
        guard !hosts.isEmpty else { return askServer() }
        ListPanel.show("Servers", hosts.map(\.title), over: window, actions: [
            .init(title: "Connect") { [weak self] in self?.connect(hosts[$0].name) },
            .init(title: "Connect Here") { [weak self] in self?.connect(hosts[$0].name, here: true) },
            .init(title: "Another Server...") { [weak self] _ in self?.askServer() },
        ])
    }

    private func askServer() {
        TextPrompt.ask("Connect to which server?", "A name, user@name or user@name:port. The hosts in .ssh/config are listed here when there are any.",
                       button: "Connect", over: window) { [weak self] text in
            guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            self?.connect(text)
        }
    }

    /// Runs ssh in a new tab, or at this prompt.
    func connect(_ server: String, here: Bool = false) {
        guard let arguments = SSHHosts.arguments(server) else { return session.speaker.say("That is not a server's name") }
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
            .init(title: "Go To") { [weak self] row in self.map { $0.answer($0.session.review.move(toLink: links[row])) } },
        ])
    }

    func showHistory() {
        let history = Array(session.history.reversed()), text = session.spokenText
        guard !history.isEmpty else { return session.speaker.say("No command has finished yet") }
        ListPanel.show("Commands of This Tab", history.map {
            "\($0.command), \($0.status.map { "exit status \($0)" } ?? "no exit status"), \(TerminalSession.duration($0.seconds))"
        }, over: window, actions: [
            .init(title: "Go To") { [weak self] row in self.map { $0.answer($0.session.review.moveToCommand(fromEnd: row + 1)) } },
            .init(title: "Read Output") { [weak self] in
                guard let session = self?.session else { return }
                _ = session.review.moveToCommand(fromEnd: $0 + 1)
                let lines = session.review.outputOfCommand().map(text.line).filter { !$0.isEmpty }
                session.speaker.say(lines: lines.isEmpty ? ["No output"] : lines, interrupting: true)
            },
            .init(title: "Copy Output") { [weak self] in
                guard let self else { return }
                _ = session.review.moveToCommand(fromEnd: $0 + 1)
                copy(session.review.outputOfCommand().joined(separator: "\n"), "Copied")
            },
            .init(title: "Run Again") { [weak self] in
                guard let session = self?.session, let problem = session.run(history[$0].command) else { return }
                session.speaker.say(problem)
            },
        ])
    }

    /// Everything Mint can do, by name.
    func showPalette() {
        let all = commands.allCommands.filter { $0.id != "commands.show" }
        ListPanel.show("Commands", all.map { command in
            let keys = commands.chords(for: command.id, layer: .always).map(\.description).joined(separator: " or ")
            return keys.isEmpty ? command.title : "\(command.title), \(keys)"
        }, over: window, filterFirst: true, actions: [.init(title: "Run") { [weak self] in self?.run(all[$0]) }])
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
                       button: "Watch", over: window) { [weak self] text in
            guard let self, let text else { return }
            session.speaker.say(session.watchText(text))
        }
    }

    func copy(_ text: String, _ what: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        session.speaker.say(what)
    }

    // MARK: Window

    public func windowDidBecomeKey(_ notification: Notification) { terminal.focusChanged(window?.firstResponder === terminal) }

    public func windowDidResignKey(_ notification: Notification) {
        terminal.focusChanged(false)
        session.speaker.stop()
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !session.hasEnded, let program = session.foregroundProgram else { return true }
        let alert = NSAlert()
        alert.messageText = "Close while \(program) is running?"
        alert.informativeText = "Closing the window ends it."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { [weak self] in if $0 == .alertFirstButtonReturn { self?.close() } }
        return false
    }

    public func windowWillClose(_ notification: Notification) {
        session.isActive = false
        session.close()
        onClose?(self)
    }

    public var runningProgram: String? { session.hasEnded ? nil : session.foregroundProgram }
}

extension TerminalWindowController: TerminalSessionDelegate {
    func sessionScreenChanged(_ session: TerminalSession) { terminal.screenChanged() }

    func sessionTitleChanged(_ session: TerminalSession) { window?.title = session.title.isEmpty ? "Mint" : session.title }

    func session(_ session: TerminalSession, asksToType text: String, because line: String) {
        // One question at a time, however often the line comes.
        guard let window, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Type \"\(text)\" and Return?"
        alert.informativeText = "A trigger matched this line: \(line)"
        alert.addButton(withTitle: "Type")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { session.type(text) } }
    }

    func session(_ session: TerminalSession, endedWithStatus status: Int, after seconds: TimeInterval) {
        // A shell that ends at once did not start properly: keep what it printed.
        if seconds < 1, status != 0 {
            session.speaker.say("The shell ended with status \(status)", interrupting: false)
            window?.title = "Shell ended with status \(status)"
        } else {
            close()
        }
    }
}
