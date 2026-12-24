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
    public var openWindow: ((_ folder: String?, _ asTabOf: NSWindow?) -> Void)?
    public var showSettings: (() -> Void)?
    public var onClose: ((TerminalWindowController) -> Void)?

    public init(settings: SettingsStore, commands: MintCommands, speaker: Speaker, launch: ShellLaunch, version: String) throws {
        self.settings = settings
        self.commands = commands
        session = TerminalSession(settings: settings.value, speaker: speaker, columns: 80, rows: 24, version: version, shell: launch.executable)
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
        session.speaker.say(text)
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

    func paste() {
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
