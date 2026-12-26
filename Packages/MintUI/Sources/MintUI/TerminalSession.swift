import AppKit
import MintCore
import MintPlugins
import MintReader
import MintSpeech
import MintTerminal
import Synchronization

@MainActor
protocol TerminalSessionDelegate: AnyObject {
    func sessionScreenChanged(_ session: TerminalSession)
    func sessionTitleChanged(_ session: TerminalSession)
    /// A trigger wants to type something.
    func session(_ session: TerminalSession, asksToType text: String, because line: String)
    /// tmux started in control mode: its windows are to be tabs.
    func session(_ session: TerminalSession, startsTmux control: TmuxControl) -> TmuxSession?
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
        /// Where it was started, when that is known: on this Mac, or on the server of the ssh with this number.
        var folder: String?
        var server: pid_t?
        /// The id of the plugin that ran it.
        var plugin: String?
    }

    private static var count = 0
    /// Its number for plugins.
    let id: Int = {
        count += 1
        return count
    }()
    var plugins: PluginCenter? {
        didSet {
            plugins?.add(self)
            applyEffective()
        }
    }
    let engine: TerminalEngine
    let review: ReviewCursor
    let speaker: Speaker
    let sounds: SoundPlayer
    weak var delegate: (any TerminalSessionDelegate)?
    private(set) var lastCommand: LastCommand?
    private(set) var title = ""
    private(set) var folder: String?
    private(set) var hasEnded = false
    /// Reading of new output is paused (a key toggles it); answers to keys go on.
    var isQuiet = false
    /// Code reading switched by its key; nil as the settings and the program's rule say.
    private var codeReading: Bool?
    private var indentation = Indentation()

    func toggleCodeReading() -> String {
        codeReading = !settings.readsCode
        applyEffective()
        return settings.readsCode ? "Code reading on" : "Code reading off"
    }

    /// Lines as they are read now.
    var spokenText: SpokenText { SpokenText(settings) }

    /// The user looks at this session: only then it speaks.
    var isActive = false {
        didSet {
            updateSecureEntry()
            if isActive { plugins?.cameToFront(self) }
        }
    }
    /// The review layer is on: typing then leaves the review cursor and the view where they are.
    var isReviewing = false

    let reader: ScreenReader
    private var pty: (any TerminalConnection)?
    /// tmux runs here in control mode and has its own tabs.
    private(set) var tmux: TmuxSession?
    /// This session is a pane of tmux.
    var tmuxPane: TmuxPane? { pty as? TmuxPane }
    /// A pane of tmux on another machine.
    private var isRemoteTmux = false
    private weak var remoteTmux: TmuxSession?
    /// What was in the pane before is being fetched.
    private var isFilling = false
    /// As they are while the program in front runs, and as they are in general.
    private var settings: MintSettings
    private var allSettings: MintSettings
    private var program: String
    private var triggers: TriggerSet
    private var running: Running?
    /// `server` is the ssh it ran in, for a command on a server; the folder is then one there.
    private struct Running { var command: String, start: Date, folder: String?, server: pid_t?, plugin: PluginRun? }
    var runningCommand: String? { running?.command }
    /// What would end with the terminal: the program in front, or a command that the shell itself
    /// runs, such as a function or a loop.
    var runningName: String? {
        guard !hasEnded else { return nil }
        if let foregroundProgram { return foregroundProgram }
        guard let line = running?.command.split(whereSeparator: \.isNewline).first else { return running == nil ? nil : "a command" }
        return line.count > 60 ? line.prefix(60) + "..." : String(line)
    }
    var isConnected: Bool { connection != nil || isRemoteTmux }
    /// The ssh that runs here, while its server's shell tells of its own commands.
    private var connection: Running?
    private var historyBeforeServer = 0
    /// Where the sockets of ssh connections of this tab are.
    private let control = FileManager.default.temporaryDirectory.appendingPathComponent("mint-\(UUID().uuidString.prefix(8))")
    private var channel: ServerChannel?
    /// The server's shell, when Mint's script told it.
    private var remoteShell: String?
    /// The terminal it has there.
    private var remoteTerminal: String?
    /// A question whose answer may not be shown, and whether that is so.
    private var question: (prompt: PasswordPrompt, isPassword: Bool)?
    private var isOnServer: Bool { pty?.foregroundProgram == "ssh" }
    /// A finished command whose status waits for the prompt, which may show it.
    private var ended: (status: Int?, prompt: String, promptIsDone: Bool)?
    private var statusReading = ExitStatusReading()
    private var statusTimer: Timer?
    private let started = Date()
    private var newImages: [TerminalImage] = []
    private var lastImage: (title: String, time: Date)?
    private var isRecognizing = false
    private var settleTimer: Timer?
    private var firstChange: Date?
    private var suggestionTimer: Timer?
    private var announcedSuggestion: String?

    /// What the reader thread leaves for the main thread, which is woken once for all of it.
    private struct Inbox {
        var events: [TerminalEvent] = []
        var isScheduled = false
    }
    private let inbox = Mutex(Inbox())

    // Tab completions
    private var tabPressed = false
    private var completionTimer: Timer?
    /// The list that has the arrow keys, and the place in it. Fish keeps its own selection, which
    /// follows; it has none until the first move, so that typing on continues what was typed.
    private var completions: (list: CompletionList, index: Int, typed: String, shellHasSelection: Bool)?
    private let shellName: String
    /// Mint has said what this redraw shows.
    private var quietUntil = Date.distantPast
    /// The server's shell tells of its prompt, and no command runs there.
    var isAtServerPrompt: Bool { isOnServer && connection != nil && running == nil && InputLine(engine.snapshot()).isMarked }
    var currentShell: String { isOnServer ? remoteShell ?? "" : tmuxPane?.shell ?? shellName }
    private var completesInShell: Bool { currentShell == "fish" }

    init(settings: MintSettings, speaker: Speaker, sounds: SoundPlayer, columns: Int, rows: Int, version: String, shell: String = "") {
        shellName = (shell as NSString).lastPathComponent
        program = shellName
        allSettings = settings
        self.settings = settings.effective(for: shellName)
        triggers = TriggerSet(settings.triggers)
        self.sounds = sounds
        self.speaker = speaker
        engine = TerminalEngine(columns: columns, rows: rows, scrollbackLines: settings.scrollbackLines, version: "Mint \(version)")
        engine.setAllowsClipboardWrite(settings.programsMaySetClipboard)
        reader = ScreenReader(engine: engine, settings: settings)
        review = ReviewCursor(engine: engine, settings: settings)
        applyEffective()
    }

    func start(_ launch: ShellLaunch, columns: Int, rows: Int) throws {
        var environment = launch.environment
        if environment["MINT_SSH"] != nil {
            try? FileManager.default.createDirectory(at: control, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            environment["MINT_CONTROL"] = control.path
        }
        let pty = try PseudoTerminal(executable: launch.executable, arguments: launch.arguments, environment: environment,
                                     folder: launch.folder, columns: columns, rows: rows)
        let stream = TmuxStream(pty)
        self.pty = stream
        pty.startReading(onOutput: { [weak self, engine] bytes in
            stream.process(bytes, plain: { bytes in
                let (events, reply) = engine.process(bytes)
                pty.write(reply)
                self?.received(events)
            }, started: { output, isAlone in
                let control = TmuxControl(output: output, isAlone: isAlone) { event in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.tmux?.handle(event) } }
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.tmuxStarted(control) } }
                return control
            })
        }, onExit: { [weak self] status in
            DispatchQueue.main.async { self?.shellEnded(status) }
        })
    }

    private func tmuxStarted(_ control: TmuxControl) {
        guard !hasEnded, let tmux = delegate?.session(self, startsTmux: control) else { return control.abort() }
        self.tmux = tmux
        tmux.findChannel = { [weak self] in
            guard let self, let process = pty?.foregroundProcess else { return nil }
            return serverChannel ?? ServerChannel(process: process, folder: self.control)
        }
        tmux.onEnd = { [weak self] in self?.tmux = nil }
    }

    /// Shows a pane of tmux. `isOld`: it was there before Mint, so what is in it is not read.
    func attach(_ id: Int, of control: TmuxControl, columns: Int, rows: Int, isOld: Bool, remote: TmuxSession? = nil) {
        let isRemote = remote != nil
        isRemoteTmux = isRemote
        remoteTmux = remote
        let pane = TmuxPane(id: id, control: control, engine: engine, columns: columns, rows: rows, isRemote: isRemote) { [weak self] in self?.received($0) }
        pty = pane
        isFilling = true
        pane.fill(historyLines: allSettings.scrollbackLines) { [weak self, engine] in
            // Here, before the next output: the main thread may be late.
            let old = isOld ? ScreenReader.Moment(engine) : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isFilling = false
                    if let old { self.reader.takeAsRead(old) }
                    self.received([])
                }
            }
        }
    }

    func apply(_ settings: MintSettings) {
        if settings.scrollbackLines != allSettings.scrollbackLines { engine.setScrollback(lines: settings.scrollbackLines) }
        engine.setAllowsClipboardWrite(settings.programsMaySetClipboard)
        allSettings = settings
        triggers = TriggerSet(settings.triggers)
        applyEffective()
        updateSecureEntry()
    }

    private func applyEffective() {
        settings = allSettings.effective(for: program)
        if let codeReading { settings.readsCode = codeReading }
        review.settings = settings
        var forReader = settings
        // Triggers, watches and plugins need the output also when it is not read.
        let needsAll = !triggers.isEmpty || watchedText != nil || plugins?.manager.listens(to: "line") == true
        forReader.speaksOutput = settings.speaksOutput || needsAll
        reader.settings = forReader
        reader.mostLines = needsAll ? 20_000 : 400
    }

    private func checkProgram() {
        let now = hasEnded ? shellName : pty?.foregroundProgram ?? tmuxPane?.shell ?? shellName
        guard now != program else { return }
        program = now
        applyEffective()
    }

    func close() {
        settleTimer?.invalidate()
        suggestionTimer?.invalidate()
        statusTimer?.invalidate()
        completionTimer?.invalidate()
        quietTimer?.invalidate()
        firstTimer?.invalidate()
        forgetPluginRuns()
        // Only the connection: tmux goes on.
        tmux?.ended("")
        tmux = nil
        pty?.hangUp()
        pty = nil
        channel = nil
        try? FileManager.default.removeItem(at: control)
    }

    var foregroundProgram: String? { pty?.foregroundProgram }

    /// As shells report it. Foundation's calls can ask the network and wait for it.
    private static var hostName: String {
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, name.count - 1)
        return name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// Where a new window of this one starts: the shell's folder, when it is on this Mac.
    var localFolder: String? {
        // A server can have the name of this Mac.
        guard connection == nil, !isRemoteTmux, let folder, let url = URL(string: folder), url.isFileURL || !folder.contains("://") else { return nil }
        let host = url.host() ?? ""
        guard host.isEmpty || host == "localhost" || host == Self.hostName || host + ".local" == Self.hostName else { return nil }
        let path = url.path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    private var serverFolder: String? { folder.flatMap(URL.init(string:))?.path(percentEncoded: false) }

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
        if quietTimer != nil { restartQuietTimer() }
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
        case .bell: feedback(.bell)
        case .image(let image):
            // A video is one picture after another.
            let isNext = lastImage?.title == image.title && Date().timeIntervalSince(lastImage!.time) < 1
            if !isNext { newImages.append(image) }
            lastImage = (image.title, Date())
        case .titleChanged(let text):
            title = text
            delegate?.sessionTitleChanged(self)
        case .folderChanged(let url): folder = url
        case .notification(let title, let body):
            tell(title.isEmpty ? "Mint" : title, body)
        case .progress(let percent, let failed):
            if failed { tell("Mint", "Progress stopped with an error") } else if let percent { tellProgress(percent, bar: "reported", line: "\(percent) percent") }
        case .progressEnded: break
        case .clipboardWrite(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .promptStarted: break
        case .inputStarted:
            ended?.promptIsDone = true
            typeFirst()
        case .commandStarted(let command):
            if isOnServer {
                // Without a running command this is ssh itself, already in front.
                if connection == nil, let ssh = running {
                    connection = ssh
                    historyBeforeServer = history.count
                    running = nil
                }
                let sign = "mint-remote-shell "
                if command.hasPrefix(sign) {
                    let words = command.dropFirst(sign.count).split(separator: " ", maxSplits: 1).map(String.init)
                    remoteShell = words.first ?? ""
                    remoteTerminal = words.count == 2 && InputMode.isTerminal(words[1]) ? words[1] : nil
                    break
                }
            }
            let server = isRemoteTmux ? remoteTmux?.channel?.process : connection == nil ? nil : pty?.foregroundProcess
            running = Running(command: command, start: Date(), folder: server == nil && !isRemoteTmux ? localFolder : serverFolder, server: server, plugin: awaited)
            awaited = nil
            unreadBy = running?.plugin?.id
            plugins?.manager.send(.start(command: command, folder: running?.folder, plugin: unreadBy), terminal: id, runner: unreadBy)
            progress = ProgressSteps()
            workingTexts = []
        case .commandEnded(let status):
            // Shells also report an end without a command, after Return on an empty line.
            var endedServer = false
            if let connection, !isOnServer {
                // The connection is over; "exit" and what else ran on the server has no end of its own.
                running = connection
                endedServer = true
                self.connection = nil
                remoteShell = nil
                remoteTerminal = nil
            } else if let running, allSettings.setsUpServers, running.command.hasPrefix("ssh "), let status, ![0, 130, 255].contains(status),
                      Date().timeIntervalSince(running.start) < 10, SSHHosts.isLogin(running.command) {
                // Routers and the like know no shell. ssh's own problems end with 255.
                tell("Mint", "If this server did not let you in, turn off commands on servers in Settings, Terminal, or type command ssh")
            }
            guard let running else {
                // The shell did not run it, because of a syntax error for example.
                if let awaited {
                    self.awaited = nil
                    finished.append((PluginCommandRun(command: awaited.command, status: status, seconds: 0, folder: localFolder, plugin: awaited.id), awaited))
                }
                break
            }
            lastCommand = LastCommand(command: running.command, status: status, seconds: Date().timeIntervalSince(running.start), folder: running.folder, server: running.server, plugin: running.plugin?.id)
            self.running = nil
            finished.append((lastCommand!.forPlugins, running.plugin))
            ended = (status, "", false)
            // In the order of the screen: ssh stands before what ran on its server.
            commandEnded(lastCommand!, at: endedServer ? min(historyBeforeServer, history.count) : history.count)
        }
    }

    private func read() {
        guard !isFilling else { return settleTimer = nil }
        settleTimer = nil
        firstChange = nil
        checkProgram()
        let printed = reader.update()
        trackCursor()
        tellPlugins(printed)
        var spoken = applyTriggers(printed)
        let prompt = settings.speaksOutput ? spoken.filter { $0.kind == .prompt }.map(\.text).joined(separator: " ") : ""
        let status = statusMessage(prompt: prompt)
        if !settings.speaksOutput { spoken.removeAll { $0.kind != .reply } }
        let hasImages = !newImages.isEmpty && settings.speaksOutput
        tellImages(&spoken)
        if let status {
            // After the output, before the new prompt.
            let index = spoken.lastIndex { $0.kind != .prompt }.map { $0 + 1 } ?? 0
            spoken.insert(Spoken(status, .message), at: index)
        }
        watchForPassword()
        updateSecureEntry()
        if Date() < quietUntil { spoken.removeAll { $0.kind == .reply } }
        watchCompletions(&spoken)
        if typedInList != nil, completionTimer?.isValid != true { announcePicked() }
        watchSuggestion()
        let changedPlaces = readChangedPlaces()
        guard isActive else {
            if !hasNews, hasImages || spoken.contains(where: { $0.kind == .output }) {
                hasNews = true
                feedback(.otherTab)
            }
            return
        }
        if !isQuiet || spoken.first?.kind == .reply { applyReaders(&spoken) }
        let text = SpokenText(settings)
        if let first = spoken.first, first.kind == .reply {
            // Already in words: characters have been named, and lines are read as they are.
            // On a page of several lines, those with symbols alone are left out as in output.
            let words = spoken.count == 1 ? text.answer : text.line
            speaker.say(spoken.map { SpeechItem(indented($0, $0.text.count > 1 ? words($0.text) : $0.text), Self.role($0.kind)) }.filter { !$0.text.isEmpty }, interrupting: true)
        } else if !isQuiet {
            var items: [SpeechItem] = []
            func sayItems() {
                if items.count > 401 { items = [SpeechItem("\(items.count - 400) lines skipped", .message)] + items.suffix(400) }
                if !items.isEmpty { speaker.say(items, interrupting: false) }
                items = []
            }
            for line in spoken {
                // In the order of the screen: what stands before a bar is said before it.
                if line.kind == .progress || line.kind == .working { sayItems() }
                if line.kind == .progress {
                    tellProgress(line.percent, bar: line.bar, line: line.text)
                    continue
                }
                if line.kind == .working {
                    tellWorking(line.text)
                    continue
                }
                let words = text.line(line.text)
                if !words.isEmpty { items.append(SpeechItem(indented(line, colorName(line).map { "\($0): \(words)" } ?? words), Self.role(line.kind), pitch: pitch(line))) }
            }
            sayItems()
        }
        for place in changedPlaces { speaker.say(place, .output, interrupting: false) }
    }

    /// The review cursor goes along when the program's cursor moved, but does not break off a selection.
    private func trackCursor() {
        guard settings.tracksCursor, review.isLeftBehind, !review.isSelecting else { return }
        review.reset()
        engine.scroll(.bottom)
    }

    /// New pictures, between the lines they stand between.
    private func tellImages(_ spoken: inout [Spoken]) {
        let images = newImages
        newImages = []
        guard settings.speaksOutput, !images.isEmpty else { return }
        let current = engine.images
        func add(_ text: String, at row: Int?) {
            let index = spoken.firstIndex { line in line.kind == .prompt || (row != nil && line.row.map { $0 > row! } == true) } ?? spoken.count
            spoken.insert(Spoken(text, .message), at: index)
        }
        if images.count > 5 { return add("\(images.count) images", at: nil) }
        // Lines may have scrolled since.
        for image in images { add(image.title, at: (current.first { $0.id == image.id } ?? image).rows?.lowerBound) }
    }

    /// The picture at the review cursor. Until that is moved it stands behind the output, so then
    /// it is the last picture in the window.
    var imageAtReview: TerminalImage? {
        let here = review.position
        if let image = engine.image(row: here.row, column: here.column) ?? engine.image(row: here.row) { return image }
        guard !review.isPlaced else { return nil }
        let visible = engine.visibleRows
        return visible.reversed().lazy.compactMap { [engine] in engine.image(row: $0) }.first
    }

    /// Reads the text in the picture at the review cursor, on this Mac. Only when asked.
    func recognizeImage() {
        guard !isRecognizing else { return speaker.say("Still recognising") }
        guard let image = imageAtReview else { return speaker.say("No image here") }
        guard let picture = engine.picture(image.id) else { return speaker.say("The image is no longer there") }
        isRecognizing = true
        speaker.say("Recognising")
        Task { [weak self] in
            let content = try? await PictureReader.read(picture)
            guard let self else { return }
            isRecognizing = false
            guard isActive else { return }
            let words = SpokenText(settings)
            var items = [SpeechItem(words.line(image.title), .message)]
            guard let content else { return speaker.say(items + [SpeechItem("It could not be recognised", .message)], interrupting: false) }
            if !content.subjects.isEmpty { items.append(SpeechItem("Probably shows: " + content.subjects.joined(separator: ", "), .message)) }
            let lines = content.lines.map(words.line).filter { !$0.isEmpty }
            items.append(SpeechItem(lines.isEmpty ? "No text found" : "Text:", .message))
            speaker.say(items + lines.map { SpeechItem($0, .output) }, interrupting: false)
        }
    }

    private func indented(_ line: Spoken, _ words: String) -> String {
        // Single characters are typed or moved over, not lines.
        guard settings.readsCode, line.kind == .output || (line.kind == .reply && line.text.count > 1), !words.isEmpty else { return words }
        let change = indentation.change(to: line.indent)
        return change.isEmpty ? words : change + ", " + words
    }

    private static func role(_ kind: Spoken.Kind) -> SpeechRole {
        switch kind {
        case .reply: .keys
        case .output, .progress, .working: .output
        case .prompt: .prompt
        case .message: .message
        }
    }

    /// Red highest, yellow a little higher, other colours lower than plain lines.
    private func pitch(_ line: Spoken) -> Double {
        guard settings.colorPitch != .none, line.kind == .output, let color = line.color else { return 1 }
        let name = StyleNames.name(color)
        if name.contains("red") { return 1.3 }
        if name.contains("yellow") { return 1.15 }
        return settings.colorPitch == .all ? 0.85 : 1
    }

    private func colorName(_ line: Spoken) -> String? {
        guard settings.colorReading != .none, line.kind == .output, let color = line.color else { return nil }
        let name = StyleNames.name(color)
        return settings.colorReading == .all || name.contains("red") || name.contains("yellow") ? name : nil
    }

    // MARK: Sounds, triggers and watching

    func feedback(_ event: FeedbackEvent, _ command: LastCommand? = nil) {
        let f = allSettings.feedback(event)
        sounds.play(f.sound, volume: f.volume)
        guard !f.text.isEmpty else { return }
        let text = f.text.replacingOccurrences(of: "{command}", with: command.map { SpokenText(settings).line($0.command) } ?? "")
            .replacingOccurrences(of: "{status}", with: command?.status.map(String.init) ?? "unknown")
            .replacingOccurrences(of: "{duration}", with: command.map { Self.duration($0.seconds) } ?? "")
        if event == .longCommand { tell("Mint", text) } else { speaker.say(text, interrupting: false) }
    }

    /// Says something, also while the user is elsewhere; then macOS shows it as well.
    private func tell(_ title: String, _ text: String) {
        speaker.say([title == "Mint" ? "" : title, text].filter { !$0.isEmpty }.joined(separator: ": "), interrupting: false)
        if !NSApplication.shared.isActive { Notifier.post(title, text) }
    }

    private func commandEnded(_ command: LastCommand, at index: Int) {
        history.insert(command, at: index)
        if history.count > 1000 { history.removeFirst() }
        feedback(command.status == 0 ? .success : .failure, command)
        if watchesEnd {
            watchesEnd = false
            tell("Mint", "\(SpokenText(settings).line(command.command)) ended, exit status \(command.status.map(String.init) ?? "unknown")")
        } else if !isActive, command.seconds >= allSettings.longCommand {
            feedback(.longCommand, command)
        }
    }

    private func applyTriggers(_ spoken: [Spoken]) -> [Spoken] {
        guard !triggers.isEmpty || watchedText != nil else { return spoken }
        return spoken.compactMap { line in
            guard [.output, .progress, .working].contains(line.kind) else { return line }
            if let text = watchedText, line.text.localizedCaseInsensitiveContains(text) {
                watchedText = nil
                tell("Mint", SpokenText(settings).line(line.text))
            }
            var result: Spoken? = line
            for hit in triggers.hits(line, program: program) {
                sounds.play(hit.trigger.sound)
                if hit.trigger.marks, let row = line.row { review.addMark(row: row) }
                if hit.trigger.silences { result = nil }
                if !hit.spoken.isEmpty {
                    result = nil
                    speaker.say(hit.spoken, interrupting: false)
                }
                if hit.trigger.notifies { Notifier.post(hit.trigger.name.isEmpty ? "Mint" : hit.trigger.name, hit.spoken.isEmpty ? line.text : hit.spoken) }
                if !hit.trigger.types.isEmpty { delegate?.session(self, asksToType: hit.trigger.types, because: line.text) }
            }
            return result
        }
    }

    // MARK: Plugins

    /// A command that a plugin ran, and who waits for its end.
    private struct PluginRun {
        var id: String
        var command: String
        var ended: (@MainActor (PluginCommandRun?) -> Void)?
    }
    /// Typed, but the shell has not started it yet.
    private var awaited: PluginRun?
    /// Ended, and to be told once the screen has all of the output.
    private var finished: [(run: PluginCommandRun, by: PluginRun?)] = []
    /// The plugin whose command printed what is read next.
    private var unreadBy: String?

    func pluginsChanged() { applyEffective() }

    private func tellPlugins(_ printed: [Spoken]) {
        let ended = finished
        finished = []
        if let manager = plugins?.manager {
            let lines = printed.filter { $0.kind == .output }.map(\.text)
            if !lines.isEmpty, manager.listens(to: "line") { manager.send(.lines(lines), terminal: id, runner: unreadBy) }
            for (index, item) in ended.enumerated() {
                var run = item.run
                // Of several commands that ended at once only the last one's output can be told apart.
                if index == ended.count - 1, running == nil, item.by?.ended != nil || manager.listens(to: "finish") { run.output = pluginOutput }
                manager.send(.finish(run), terminal: id, runner: item.by?.id)
                item.by?.ended?(run)
            }
        }
        if running == nil { unreadBy = nil }
    }

    /// Plugins that change how lines are read get only what will be read.
    private func applyReaders(_ spoken: inout [Spoken]) {
        guard let manager = plugins?.manager, manager.listens(to: "reader") else { return }
        let places = Array(spoken.indices.filter { [.output, .prompt].contains(spoken[$0].kind) }.suffix(400))
        guard !places.isEmpty else { return }
        let command = running?.command ?? lastCommand?.command
        let texts = manager.read(places.map { PluginLine(text: spoken[$0].text, kind: spoken[$0].kind == .prompt ? "prompt" : "output", command: command, program: program) })
        for (place, text) in zip(places, texts).reversed() {
            if let text { spoken[place].text = text } else { spoken.remove(at: place) }
        }
    }

    /// The terminal goes away: nobody must wait for what no longer comes.
    private func forgetPluginRuns() {
        let waiting = [awaited, running?.plugin, connection?.plugin] + finished.map(\.by)
        awaited = nil
        running?.plugin = nil
        connection?.plugin = nil
        finished = []
        for run in waiting { run?.ended?(nil) }
    }

    func pluginRun(_ command: String, by id: String, ended: (@MainActor (PluginCommandRun?) -> Void)?) -> String? {
        guard awaited == nil else { return "A command is starting" }
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return "There is no command" }
        // Without marks it is not known whether something was typed already, which would run with it.
        guard InputLine(engine.snapshot()).isMarked || running != nil else { return "The shell does not tell Mint where its prompt is" }
        if let problem = run(command) { return problem }
        awaited = PluginRun(id: id, command: command, ended: ended)
        starts += 1
        let start = starts
        // Some shells stay at the prompt with a command they cannot read.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, starts == start, let late = awaited else { return }
            awaited = nil
            late.ended?(nil)
        }
        return nil
    }
    private var starts = 0

    func pluginType(_ text: String) -> String? { isReadingPassword ? "A password is asked for" : insertText(text) }

    /// Text and Return for the program that runs.
    func pluginAnswer(_ text: String) -> String? {
        if isReadingPassword { return "A password is asked for" }
        if let problem = insertionProblem(text) { return problem }
        guard running != nil else { return "No command is running" }
        type(text)
        return nil
    }

    /// Typed at the first prompt, for windows opened to run something.
    var firstCommand: String? {
        didSet {
            guard firstCommand != nil else { return }
            // Shells without marks do not tell when they are ready.
            firstTimer = .scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.typeFirst() } }
        }
    }
    private var firstTimer: Timer?

    private func typeFirst() {
        guard let command = firstCommand else { return }
        firstCommand = nil
        firstTimer?.invalidate()
        type(command)
    }

    func type(_ text: String) {
        guard !hasEnded else { return }
        prepareForInput(.enter)
        pty?.write(Data((text + "\r").utf8))
    }

    private(set) var history: [LastCommand] = []
    private var watchesEnd = false
    private var watchedText: String? { didSet { applyEffective() } }
    private var quietTimer: Timer?
    private var hasNews = false
    private var progress = ProgressSteps()
    private static let tones = ProgressSoundPlayer()

    /// Each returns what to say.
    func watchEnd() -> String {
        guard running != nil else { return "No command is running" }
        watchesEnd.toggle()
        return watchesEnd ? "You will be told when it ends" : "Not watching"
    }

    func watchText(_ text: String) -> String {
        watchedText = text.isEmpty ? nil : text
        return text.isEmpty ? "Not watching" : "You will be told when it prints \(text)"
    }

    static let quietSeconds = 10.0

    func watchQuiet() -> String {
        if quietTimer != nil {
            quietTimer?.invalidate()
            quietTimer = nil
            return "Not watching"
        }
        restartQuietTimer()
        return "You will be told when nothing is printed for \(Int(Self.quietSeconds)) seconds"
    }

    private func restartQuietTimer() {
        quietTimer?.invalidate()
        quietTimer = .scheduledTimer(withTimeInterval: Self.quietSeconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.quietTimer = nil
                self?.tell("Mint", "Nothing new for \(Int(Self.quietSeconds)) seconds")
            }
        }
    }

    /// What stood beside the spinners of this command, without numbers, which may count seconds.
    private var workingTexts: Set<String> = []
    private var lastWorking = Date.distantPast

    /// "Working" once for each command, then only new texts, not more often than they can be followed.
    private func tellWorking(_ text: String) {
        guard settings.progress != .none else { return }
        let words = SpokenText(settings).line(text), key = text.filter { !$0.isNumber }
        if workingTexts.isEmpty {
            speaker.say(words.isEmpty ? "Working" : "Working, \(words)", .output, interrupting: false)
        } else if words.isEmpty || workingTexts.contains(key) || Date().timeIntervalSince(lastWorking) < 2 {
            return
        } else {
            speaker.say(words, .output, interrupting: false)
        }
        workingTexts.insert(key)
        lastWorking = Date()
    }

    private func tellProgress(_ percent: Int, bar: String, line: String) {
        guard isActive, !isQuiet else { return }
        switch settings.progress {
        case .none: break
        case .tones: if progress.step(percent, bar: bar, size: 1) != nil, speaker.recorder == nil { Self.tones.play(percent: percent) }
        case .tenPercent: if let step = progress.step(percent, bar: bar) { speaker.say("\(step) percent", interrupting: false) }
        case .lines: if progress.step(percent, bar: bar) != nil { speaker.say(SpokenText(settings).line(line), .output, interrupting: false) }
        }
    }

    // MARK: Watched places

    private struct Place {
        /// In full-screen programs a line of the screen, else a line that moves with its text.
        var screenRow: Int?
        var mark: TextMark?
        var isFollowed = false
        var last = ""
    }
    private var places: [Int: Place] = [:]

    private func text(_ place: Place) -> String? {
        if let row = place.screenRow {
            guard engine.isAlternateScreen else { return nil }
            return engine.snapshot().rows[safe: row]?.trimmedText.trimmingCharacters(in: .whitespaces)
        }
        guard let row = place.mark.flatMap(engine.position)?.row else { return nil }
        return engine.rows(row..<row + 1).first?.trimmedText.trimmingCharacters(in: .whitespaces)
    }

    func markPlace(_ number: Int) -> String {
        if let old = places[number]?.mark { engine.release(old) }
        let here = review.position
        var place = engine.isAlternateScreen ? Place(screenRow: here.row - max(0, engine.totalRows - engine.visibleRows.count)) : Place(mark: engine.mark(here))
        place.last = text(place) ?? ""
        places[number] = place
        return "Place \(number), \(SpokenText(settings).line(place.last))"
    }

    func readPlace(_ number: Int, toggleFollowing: Bool) -> String {
        guard let place = places[number] else { return "Place \(number) is not set" }
        if toggleFollowing {
            places[number]!.isFollowed.toggle()
            places[number]!.last = text(place) ?? ""
            return places[number]!.isFollowed ? "Read when it changes" : "Not read when it changes"
        }
        guard let text = text(place) else { return "Place \(number) is not on the screen" }
        return text.isEmpty ? "blank" : SpokenText(settings).line(text)
    }

    private func readChangedPlaces() -> [String] {
        places.keys.sorted().compactMap { number in
            guard places[number]!.isFollowed, let now = text(places[number]!), now != places[number]!.last else { return nil }
            places[number]!.last = now
            return isActive && !now.isEmpty ? SpokenText(settings).line(now) : nil
        }
    }

    // MARK: Regions

    /// The part of the screen the review cursor is in.
    private var regionAtReview: ScreenRegion {
        let here = review.position, start = max(0, engine.totalRows - engine.visibleRows.count)
        return ScreenRegion.around(row: here.row - start, column: here.column, in: engine.snapshot())
    }

    func readRegion() -> [String] {
        let lines = regionAtReview.text(engine.snapshot()).map { SpokenText(settings).line($0) }.filter { !$0.isEmpty }
        return lines.isEmpty ? ["blank"] : lines
    }

    func followRegion() -> String {
        guard engine.isAlternateScreen else { return "Only in full-screen programs" }
        if reader.region != nil {
            reader.follow(nil)
            return "Whole screen"
        }
        reader.follow(regionAtReview)
        return "Only this part, also when it changes by itself"
    }

    func silenceRegion() -> String {
        guard engine.isAlternateScreen else { return "Only in full-screen programs" }
        let region = regionAtReview
        if reader.silenced.contains(region) {
            reader.silence(reader.silenced.filter { $0 != region })
            return "This part is read"
        }
        reader.silence(reader.silenced + [region])
        return "This part is silent"
    }

    // MARK: Links

    func links() -> [FoundLink] {
        let last = engine.totalRows
        return LinkFinder.links(in: engine, rows: max(0, last - 2000)..<last, folder: localFolder).reversed().filter {
            if case .file = $0.target { !isRemoteTmux } else { true }
        }
    }

    /// What the action key has here. Names count from the folder the command ran in, not from where
    /// the shell is by now.
    /// On a server its disk is asked first; `found` gets nil when it did not answer.
    func actionsAtReview(_ found: @escaping @MainActor (_ actions: (here: FoundAction?, all: [FoundAction])?) -> Void) {
        var commands = history
        if let running { commands.append(LastCommand(command: running.command, status: nil, seconds: 0, folder: running.folder, server: running.server)) }
        let command = review.indexOfCommand(in: commands.map(\.command)).map { commands[$0] }
        // In a full-screen program there are no earlier commands to look at.
        let owner = engine.isAlternateScreen ? commands.last : command, headers = review.headersAbove
        let isOnServer = owner?.server != nil || (owner == nil && connection != nil) || isRemoteTmux
        guard isOnServer else {
            return found(review.actions(ActionFinder(command: owner?.command ?? "", folder: owner?.folder ?? localFolder, headers: headers), command: command?.command))
        }
        // Addresses and commands need no disk, and a connection that ended can no longer be asked.
        let withoutDisk = { [review] in review.actions(ActionFinder(folders: [], isLocal: false), command: command?.command) }
        guard let channel = serverChannel, owner == nil || isRemoteTmux || owner?.server == channel.process, owner.map({ !$0.command.hasPrefix("ssh ") }) ?? true else {
            // What another ssh printed there names files of a third machine.
            return found(withoutDisk())
        }
        let place = review.position, known = owner?.folder ?? serverFolder
        Task {
            // Shells that Mint did not start may not tell their folder; tmux knows it.
            let folder = known == nil ? await tmuxFolder() : known
            let result = await channel.resolve { [review] home, isFolder in
                review.actions(ActionFinder(command: owner?.command ?? "", folder: folder, headers: headers, serverHome: home, isFolder: isFolder), command: command?.command)
            }
            // Moved on meanwhile: the answer is about another place.
            guard review.position == place, !hasEnded else { return }
            if result == nil, let other = Optional(withoutDisk()), !other.all.isEmpty { return found(other) }
            found(result)
        }
    }

    private func tmuxFolder() async -> String? {
        guard let tmuxPane else { return nil }
        return await withCheckedContinuation { done in tmuxPane.askFolder { done.resume(returning: $0) } }
    }

    /// To the server whose prompt or program is here.
    var serverChannel: ServerChannel? {
        if isRemoteTmux { return remoteTmux?.channel }
        guard connection != nil, let process = pty?.foregroundProcess else { return nil }
        if channel?.process != process { channel = ServerChannel(process: process, folder: control) }
        return channel
    }

    // MARK: Typing for the user. Each returns what stands in the way, or nil when it was done.

    /// Runs a command at the prompt, but only at an empty one: what is there already must not run with it.
    /// `returnsAnyway`: also in shells without marks, where nobody knows whether the prompt is empty.
    func run(_ command: String, returnsAnyway: Bool = false) -> String? {
        if let problem = insertionProblem(command) { return problem }
        // The prompt of a server's shell is as good as this Mac's.
        if let program = foregroundProgram, !(isOnServer && connection != nil) { return "\(program) is running" }
        guard running == nil else { return "A command is running" }
        let line = InputLine(engine.snapshot())
        guard line.isMarked else {
            // Without the shell's marks nobody knows whether something was typed.
            if returnsAnyway {
                type(command)
                return nil
            }
            paste(command)
            return "Typed, Return runs it"
        }
        guard line.text.trimmingCharacters(in: .whitespaces).isEmpty, engine.rows(engine.cursor.row..<engine.cursor.row + 1).first?.cells.contains(where: { $0.content == .prompt }) == true
        else { return "The command line is not empty" }
        type(command)
        return nil
    }

    /// One of the user's own commands, with Return.
    func send(_ command: SentCommand) -> String? {
        let text = command.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return "This command has no text yet" }
        if isReadingPassword { return "A password is asked for" }
        if tmux != nil { return "tmux is running" }
        // At the prompt of a server ssh is in front, but it is a prompt.
        let isAtServer = isOnServer && connection != nil
        if command.alsoToPrograms, running != nil || (foregroundProgram != nil && !isAtServer) {
            if let problem = insertionProblem(text) { return problem }
            type(text)
            return nil
        }
        return run(text, returnsAnyway: true)
    }

    /// Puts text at the cursor, to go on typing.
    func insertText(_ text: String) -> String? {
        if let problem = insertionProblem(text) { return problem }
        paste(text)
        return nil
    }

    private func insertionProblem(_ text: String) -> String? {
        if hasEnded { return "The shell has ended" }
        // Names are untrusted: one with a line end or an escape sequence in it could run something.
        return text.unicodeScalars.contains { $0.properties.generalCategory == .control } ? "It has control characters, so it is not typed" : nil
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

    // MARK: Completions

    private func watchCompletions(_ spoken: inout [Spoken]) {
        guard settings.usesCompletionList, let list = CompletionList(reader.screen, reader.line), list.items.count > 1 || completions != nil else {
            completions = nil
            return
        }
        if list.isHistory {
            // Typing narrows the matches down; the one that Return would take is read after a pause.
            completions = nil
            if spoken.isEmpty || spoken.first?.kind == .reply { schedule { $0.announceHistoryMatch() } }
            return
        }
        if var open = completions {
            guard completesInShell else { return }
            // Fish moved its selection: read where it went.
            guard let index = list.selectedIndex, open.shellHasSelection else { return }
            open.list = list
            open.index = index
            completions = open
            spoken = [Spoken(completionText, .reply)]
        } else if tabPressed {
            spoken = []
            schedule { $0.openCompletions() }
        }
    }

    private func schedule(_ action: @escaping @MainActor (TerminalSession) -> Void) {
        completionTimer?.invalidate()
        completionTimer = .scheduledTimer(withTimeInterval: settings.completionDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    private func openCompletions() {
        tabPressed = false
        guard isActive, let list = CompletionList(reader.screen, reader.line) else { return }
        completions = (list, list.selectedIndex ?? 0, reader.typedText, list.selectedIndex != nil)
        feedback(.completions)
        speaker.say(completionText, .keys)
    }

    private func announceHistoryMatch() {
        guard isActive, let list = CompletionList(reader.screen, reader.line), list.isHistory else { return }
        speaker.say(list.items.first(where: \.isSelected).map { SpokenText(settings).line($0.text) } ?? "No match", .keys, interrupting: false)
    }

    /// The list and the cursor before the first letter that was typed since something was read of it.
    private var typedInList: (item: String?, row: Int, column: Int, time: Date)?

    /// After a pause in typing: the item of a list such as fzf's, when typing moved the choice to
    /// another one. Long lists take a moment, so later changes of the screen are looked at too.
    private func announcePicked() {
        guard let before = typedInList else { return }
        guard isActive, reader.screen.cursorRow == before.row, Date().timeIntervalSince(before.time) < 3 else {
            typedInList = nil
            return
        }
        let item = reader.pickedItem
        guard item != before.item, reader.screen.cursorColumn != before.column else { return }
        typedInList = nil
        speaker.say(item.map { SpokenText(settings).line($0) } ?? "No match", .keys, interrupting: false)
    }

    /// "git status, Show the working tree status, 2 of 3".
    private var completionText: String {
        guard let open = completions else { return "" }
        let list = open.list, within = open.index - list.firstIndex
        guard list.items.indices.contains(within) else { return "" }
        let item = list.items[within]
        let command = open.shellHasSelection ? reader.typedText : CompletionList.command(open.typed, with: item.text)
        return [SpokenText(settings).line(command), item.description, "\(open.index + 1) of \(list.totalIsExact ? "" : "about ")\(list.total)"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Up, Down, Tab, Return and Escape belong to the open list. Anything else closes it and goes
    /// to the shell, which then continues with what was typed.
    func completionKey(_ chord: KeyChord) -> Bool {
        guard var open = completions else { return false }
        if settings.keysStopSpeech { speaker.stop() }
        let delta: Int
        switch chord {
        case KeyChord(.down), KeyChord(.tab): delta = 1
        case KeyChord(.up), KeyChord(.tab, .shift): delta = -1
        case KeyChord(.enter):
            completions = nil
            quietUntil = Date().addingTimeInterval(0.4)
            let item = open.list.items[open.index - open.list.firstIndex].text
            speaker.say(SpokenText(settings).line(open.shellHasSelection ? reader.typedText : CompletionList.command(open.typed, with: item)), .keys)
            if completesInShell {
                // Return takes the selected item without running the command.
                press((open.shellHasSelection ? [] : [(.tab, false)]) + [(.enter, false)])
            } else {
                insert(CompletionList.typed(item, isEscaped: currentShell == "zsh"), into: open.typed)
            }
            return true
        case KeyChord(.escape):
            completions = nil
            quietUntil = Date().addingTimeInterval(0.4)
            if completesInShell { press([(.escape, false)]) }
            speaker.say("Closed")
            return true
        default:
            completions = nil
            // Fish has put the item in the command: back to what was typed, then the key.
            if completesInShell, open.shellHasSelection, KeyKind(chord) == .character || KeyKind(chord) == .backspace {
                press([(.escape, false)])
            }
            return false
        }
        if completesInShell {
            // The first Tab selects the item that was already read.
            let steps = !open.shellHasSelection && delta > 0 ? 2 : 1
            press(Array(repeating: (.tab, delta < 0), count: steps))
            open.shellHasSelection = true
            completions = open
            reader.keyPressed(.tab)
        } else {
            open.index = (open.index + delta + open.list.total) % open.list.total
            completions = open
            speaker.say(completionText, .keys)
        }
        return true
    }

    private enum ListKey: UInt16 { case enter = 0x24, tab = 0x30, escape = 0x35 }

    private func press(_ keys: [(key: ListKey, shift: Bool)]) {
        for (key, shift) in keys {
            pty?.write(engine.encode(TerminalKey(code: TerminalKey.code(macKeyCode: key.rawValue), modifiers: shift ? .shift : []), optionAsAlt: .none))
        }
    }

    /// Types what is missing of a completion, for shells whose list is only text on the screen.
    private func insert(_ item: String, into typed: String) {
        let full = CompletionList.command(typed, with: item)
        let kept = zip(full, typed).prefix { $0 == $1 }.count
        pty?.write(Data((String(repeating: "\u{7F}", count: typed.count - kept) + full.dropFirst(kept) + (full.hasSuffix("/") ? "" : " ")).utf8))
    }

    // MARK: Suggestions

    private func watchSuggestion() {
        guard let suggestion = reader.suggestedCommand else {
            suggestionTimer?.invalidate()
            announcedSuggestion = nil
            return
        }
        guard settings.speaksSuggestions || !allSettings.feedback(.suggestion).sound.isEmpty, suggestion != announcedSuggestion else { return }
        suggestionTimer?.invalidate()
        suggestionTimer = .scheduledTimer(withTimeInterval: settings.suggestionDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.announceSuggestion() }
        }
    }

    private func announceSuggestion() {
        guard isActive, let suggestion = reader.suggestedCommand else { return }
        announcedSuggestion = suggestion
        feedback(.suggestion)
        if settings.speaksSuggestions { speaker.say(SpokenText(settings).line(suggestion), .keys, interrupting: false) }
    }

    var suggestionText: String { reader.suggestedCommand.map { SpokenText(settings).line($0) } ?? "No suggestion" }

    // MARK: Input

    /// Keys mean nothing to tmux where it was started.
    private func refusesForTmux(_ key: TerminalKey? = nil) -> Bool {
        guard let tmux else { return false }
        if key?.isRelease == true { return true }
        if let key, key.code == TerminalKey.code(macKeyCode: 53) { tmux.detach() } else { speaker.say("tmux is open in its own tabs. Escape detaches from it") }
        return true
    }

    func send(_ key: TerminalKey, kind: KeyKind) {
        if refusesForTmux(key) { return }
        let bytes = engine.encode(key, optionAsAlt: settings.optionAsAlt)
        guard !bytes.isEmpty else { return }
        if !key.isRelease {
            completionTimer?.invalidate()
            tabPressed = kind == .tab
            prepareForInput(kind)
            updateSecureEntry()
            if settings.tracksHighlight, kind == .character || kind == .backspace, !reader.line.isMarked {
                let start = typedInList ?? (reader.pickedItem, reader.screen.cursorRow, reader.screen.cursorColumn, Date())
                typedInList = (start.item, start.row, start.column, Date())
                schedule { $0.announcePicked() }
            } else {
                typedInList = nil
            }
            // Nothing appears on the screen for a password.
            if kind == .character, settings.keyEcho.speaksCharacters, isReadingPassword { speaker.say("star", .keys) }
        }
        pty?.write(bytes)
    }

    /// Sends what the user has set for a key instead of the key; false when nothing is set.
    func sendReplacement(for chord: KeyChord) -> Bool {
        guard let replacement = allSettings.keyReplacement(for: chord, in: program) else { return false }
        if refusesForTmux() { return true }
        let own = KeyKind(chord)
        if replacement.sendsText {
            let bytes = KeyReplacement.bytes(replacement.text)
            prepareForInput(bytes.last == 0x0d ? .enter : own == .character ? .other : own)
            pty?.write(bytes)
        } else {
            let last = replacement.keys.last.map(KeyKind.init) ?? .other
            // What is read is what the user meant with the key, unless what was sent says it better.
            let kind = replacement.keys.count == 1 && last != .other || last == .enter ? last : own == .character ? .other : own
            tabPressed = kind == .tab
            completionTimer?.invalidate()
            prepareForInput(kind)
            for key in replacement.keys { pty?.write(engine.encode(TerminalKey(chord: key), optionAsAlt: .both)) }
        }
        return true
    }

    func paste(_ text: String) {
        if refusesForTmux() { return }
        prepareForInput(.other)
        pty?.write(engine.encodePaste(text))
    }

    private func prepareForInput(_ kind: KeyKind) {
        suggestionTimer?.invalidate()
        if settings.keysStopSpeech { speaker.stop() }
        if !isReviewing {
            if settings.tracksCursor { review.reset() }
            engine.scroll(.bottom)
        }
        if kind == .enter {
            workingTexts = []
            question?.isPassword = false
        }
        reader.keyPressed(kind)
    }

    var isReadingPassword: Bool { !hasEnded && (pty?.isReadingPassword == true || question?.isPassword == true) }

    /// Behind ssh, tmux on a server or a container this Mac's terminal does not know whether the echo is off. The
    /// words of the question count until the other side has answered, and where it cannot be asked.
    private func watchForPassword() {
        guard isActive, let mode = pty.map(\.inputMode), mode == nil || mode == .keys, let prompt = PasswordPrompt(engine) else { return question = nil }
        guard question?.prompt != prompt else { return }
        question = (prompt, prompt.namesPassword)
        askForPassword(prompt, again: true)
    }

    private func askForPassword(_ prompt: PasswordPrompt, again: Bool) {
        let answered: @MainActor @Sendable (InputMode?) -> Void = { [weak self] mode in
            guard let self, question?.prompt == prompt, let mode, mode != .keys else { return }
            if mode == .lines, again {
                // Some programs ask first and turn the echo off then.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, question?.prompt == prompt else { return }
                    askForPassword(prompt, again: false)
                }
                return
            }
            question?.isPassword = mode == .password
            updateSecureEntry()
        }
        if let remoteTerminal, connection != nil, let channel = serverChannel {
            Task { answered(await channel.inputMode(of: remoteTerminal)) }
        } else if isRemoteTmux {
            tmuxPane?.askInputMode { mode in DispatchQueue.main.async { MainActor.assumeIsolated { answered(mode) } } }
        }
    }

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
        if focused {
            hasNews = false
            watchForPassword()
        }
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
        tmux?.ended("")
        tmux = nil
        collect()
        forgetPluginRuns()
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

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
