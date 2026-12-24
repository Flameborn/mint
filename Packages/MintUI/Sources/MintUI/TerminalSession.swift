import AppKit
import MintCore
import MintReader
import MintSpeech
import MintTerminal
import Synchronization

@MainActor
protocol TerminalSessionDelegate: AnyObject {
    func sessionScreenChanged(_ session: TerminalSession)
    func sessionTitleChanged(_ session: TerminalSession)
    func session(_ session: TerminalSession, endedWithStatus status: Int, after seconds: TimeInterval)
}

/// One shell: its pseudo-terminal, the engine that keeps its screen, and everything that reads
/// that screen aloud.
@MainActor
final class TerminalSession {
    struct LastCommand {
        var command: String
        var status: Int?
        var seconds: TimeInterval
    }

    let engine: TerminalEngine
    let review: ReviewCursor
    let speaker: Speaker
    weak var delegate: (any TerminalSessionDelegate)?
    private(set) var lastCommand: LastCommand?
    private(set) var title = ""
    private(set) var folder: String?
    private(set) var hasEnded = false
    /// Reading of new output is paused (a key toggles it); answers to keys go on.
    var isQuiet = false
    /// The user looks at this session: only then it speaks.
    var isActive = false { didSet { updateSecureEntry() } }
    /// The review layer is on: typing then leaves the review cursor and the view where they are.
    var isReviewing = false

    private let reader: ScreenReader
    private var pty: PseudoTerminal?
    private var settings: MintSettings
    private var running: (command: String, start: Date)?
    /// A finished command whose status waits for the prompt, which may show it.
    private var ended: (status: Int?, prompt: String, promptIsDone: Bool)?
    private var statusReading = ExitStatusReading()
    private var statusTimer: Timer?
    private let started = Date()
    private var settleTimer: Timer?
    private var firstChange: Date?
    private var suggestionTimer: Timer?
    private var announcedSuggestion: String?
    static let suggestionSound = NSSound(named: "Tink")

    /// What the reader thread leaves for the main thread, which is woken once for all of it.
    private struct Inbox {
        var events: [TerminalEvent] = []
        var isScheduled = false
    }
    private let inbox = Mutex(Inbox())

    init(settings: MintSettings, speaker: Speaker, columns: Int, rows: Int, version: String) {
        self.settings = settings
        self.speaker = speaker
        engine = TerminalEngine(columns: columns, rows: rows, scrollbackLines: settings.scrollbackLines, version: "Mint \(version)")
        engine.setAllowsClipboardWrite(settings.programsMaySetClipboard)
        reader = ScreenReader(engine: engine, settings: settings)
        review = ReviewCursor(engine: engine, settings: settings)
    }

    func start(_ launch: ShellLaunch, columns: Int, rows: Int) throws {
        let pty = try PseudoTerminal(executable: launch.executable, arguments: launch.arguments, environment: launch.environment,
                                     folder: launch.folder, columns: columns, rows: rows)
        self.pty = pty
        pty.startReading(onOutput: { [weak self, engine] bytes in
            let (events, reply) = engine.process(bytes)
            pty.write(reply)
            self?.received(events)
        }, onExit: { [weak self] status in
            DispatchQueue.main.async { self?.shellEnded(status) }
        })
    }

    func apply(_ settings: MintSettings) {
        if settings.scrollbackLines != self.settings.scrollbackLines { engine.setScrollback(lines: settings.scrollbackLines) }
        engine.setAllowsClipboardWrite(settings.programsMaySetClipboard)
        self.settings = settings
        updateSecureEntry()
        reader.settings = settings
        review.settings = settings
    }

    func close() {
        settleTimer?.invalidate()
        suggestionTimer?.invalidate()
        statusTimer?.invalidate()
        pty?.hangUp()
        pty = nil
    }

    var foregroundProgram: String? { pty?.foregroundProgram }

    /// Where a new window of this one starts: the shell's folder, when it is on this Mac.
    var localFolder: String? {
        guard let folder, let url = URL(string: folder), url.isFileURL || !folder.contains("://") else { return nil }
        let host = url.host() ?? ""
        guard host.isEmpty || host == "localhost" || host == ProcessInfo.processInfo.hostName || host + ".local" == ProcessInfo.processInfo.hostName
                || host == Host.current().localizedName else { return nil }
        let path = url.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    // MARK: Output

    nonisolated private func received(_ events: [TerminalEvent]) {
        let wake = inbox.withLock {
            $0.events += events
            defer { $0.isScheduled = true }
            return !$0.isScheduled
        }
        if wake { DispatchQueue.main.async { [weak self] in self?.collect() } }
    }

    private func collect() {
        let events = inbox.withLock {
            defer { $0 = Inbox() }
            return $0.events
        }
        for event in events { handle(event) }
        delegate?.sessionScreenChanged(self)
        scheduleReading()
    }

    /// Reads once the screen has been quiet for the cursor delay, or after a tenth of a second
    /// when a program keeps printing.
    private func scheduleReading() {
        let now = Date()
        if firstChange == nil { firstChange = now }
        guard let firstChange, settleTimer == nil || now.timeIntervalSince(firstChange) < 0.1 else { return }
        settleTimer?.invalidate()
        settleTimer = .scheduledTimer(withTimeInterval: settings.cursorDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    private func handle(_ event: TerminalEvent) {
        switch event {
        case .bell: if isActive { NSSound.beep() }
        case .titleChanged(let text):
            title = text
            delegate?.sessionTitleChanged(self)
        case .folderChanged(let url): folder = url
        case .notification(let title, let body):
            speaker.say([title, body].filter { !$0.isEmpty }.joined(separator: ": "), interrupting: false)
        case .clipboardWrite(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .promptStarted: break
        case .inputStarted: ended?.promptIsDone = true
        case .commandStarted(let command): running = (command, Date())
        case .commandEnded(let status):
            // Shells also report an end without a command, after Return on an empty line.
            guard let running else { break }
            lastCommand = LastCommand(command: running.command, status: status, seconds: Date().timeIntervalSince(running.start))
            self.running = nil
            ended = (status, "", false)
        }
    }

    private func read() {
        settleTimer = nil
        firstChange = nil
        var spoken = reader.update()
        if let status = statusMessage(prompt: spoken.filter { $0.kind == .prompt }.map(\.text).joined(separator: " ")) {
            // After the output, before the new prompt.
            let index = spoken.lastIndex { $0.kind != .prompt }.map { $0 + 1 } ?? 0
            spoken.insert(Spoken(status, .prompt), at: index)
        }
        updateSecureEntry()
        watchSuggestion()
        guard isActive else { return }
        let text = SpokenText(settings)
        if let first = spoken.first, first.kind == .reply {
            // Already in words: characters have been named, and lines are read as they are.
            speaker.say(lines: spoken.map { $0.text.count > 1 ? text.line($0.text) : $0.text }.filter { !$0.isEmpty }, interrupting: true)
        } else if !isQuiet {
            let lines = spoken.map { text.line($0.text) }.filter { !$0.isEmpty }
            if !lines.isEmpty { speaker.say(lines: lines, interrupting: false) }
        }
    }

    /// The exit status, once the whole prompt was read and did not say it.
    private func statusMessage(prompt: String) -> String? {
        statusTimer?.invalidate()
        guard var ended else {
            if !prompt.isEmpty { _ = statusReading.message(status: nil, prompt: prompt) }
            return nil
        }
        ended.prompt += (ended.prompt.isEmpty ? "" : " ") + prompt
        guard ended.promptIsDone else {
            self.ended = ended
            // Without a prompt it is said anyway.
            statusTimer = .scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.ended?.promptIsDone = true
                    self?.read()
                }
            }
            return nil
        }
        self.ended = nil
        let message = statusReading.message(status: ended.status, prompt: ended.prompt)
        return settings.speaksFailures ? message : nil
    }

    // MARK: Suggestions

    private func watchSuggestion() {
        guard let suggestion = reader.suggestedCommand else {
            suggestionTimer?.invalidate()
            announcedSuggestion = nil
            return
        }
        guard settings.speaksSuggestions || settings.suggestionSound, suggestion != announcedSuggestion else { return }
        suggestionTimer?.invalidate()
        suggestionTimer = .scheduledTimer(withTimeInterval: settings.suggestionDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.announceSuggestion() }
        }
    }

    private func announceSuggestion() {
        guard isActive, let suggestion = reader.suggestedCommand else { return }
        announcedSuggestion = suggestion
        if settings.suggestionSound, speaker.recorder == nil {
            Self.suggestionSound?.volume = 0.3
            Self.suggestionSound?.play()
        }
        if settings.speaksSuggestions { speaker.say(SpokenText(settings).line(suggestion), interrupting: false) }
    }

    var suggestionText: String { reader.suggestedCommand.map { SpokenText(settings).line($0) } ?? "No suggestion" }

    // MARK: Input

    func send(_ key: TerminalKey, kind: KeyKind) {
        let bytes = engine.encode(key, optionAsAlt: settings.optionAsAlt)
        guard !bytes.isEmpty else { return }
        if !key.isRelease {
            prepareForInput(kind)
            updateSecureEntry()
            // Nothing appears on the screen for a password.
            if kind == .character, settings.keyEcho.speaksCharacters, isReadingPassword { speaker.say("star") }
        }
        pty?.write(bytes)
    }

    func paste(_ text: String) {
        prepareForInput(.other)
        pty?.write(engine.encodePaste(text))
    }

    private func prepareForInput(_ kind: KeyKind) {
        suggestionTimer?.invalidate()
        if settings.keysStopSpeech { speaker.stop() }
        if !isReviewing {
            review.reset()
            engine.scroll(.bottom)
        }
        reader.keyPressed(kind)
    }

    private var isReadingPassword: Bool { !hasEnded && pty?.isReadingPassword == true }

    private func updateSecureEntry() {
        let wanted = switch settings.secureKeyboardEntry {
        case .off: false
        case .passwords: isActive && isReadingPassword
        case .always: isActive
        }
        SecureInput.set(wanted, for: self)
    }

    func focusChanged(_ focused: Bool) {
        isActive = focused
        if engine.wantsFocusReports { pty?.write(Data((focused ? "\u{1b}[I" : "\u{1b}[O").utf8)) }
    }

    func resize(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        let reply = engine.resize(columns: columns, rows: rows, cellWidth: cellWidth, cellHeight: cellHeight)
        pty?.resize(columns: columns, rows: rows, width: columns * cellWidth, height: rows * cellHeight)
        pty?.write(reply)
    }

    private func shellEnded(_ status: Int) {
        guard !hasEnded else { return }
        hasEnded = true
        collect()
        delegate?.session(self, endedWithStatus: status, after: Date().timeIntervalSince(started))
    }

    // MARK: Status

    var statusText: String {
        if let running {
            let name = running.command.isEmpty ? "The command" : SpokenText(settings).line(running.command)
            return "\(name) is running, \(Self.duration(Date().timeIntervalSince(running.start)))"
        }
        guard let last = lastCommand else { return "No command has finished yet" }
        var parts = [last.status.map { "Exit status \($0)" } ?? "Finished, no exit status"]
        if !last.command.isEmpty { parts.append(SpokenText(settings).line(last.command)) }
        parts.append(Self.duration(last.seconds))
        return parts.joined(separator: ", ")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 10 { return "\(seconds.formatted(.number.precision(.fractionLength(1)))) seconds" }
        let total = Int(seconds)
        func part(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }
        if total < 60 { return part(total, "second") }
        if total < 3600 { return "\(part(total / 60, "minute")) \(part(total % 60, "second"))" }
        return "\(part(total / 3600, "hour")) \(part(total % 3600 / 60, "minute"))"
    }
}
