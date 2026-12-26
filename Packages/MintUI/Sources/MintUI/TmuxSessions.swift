import AppKit
import MintReader
import MintTerminal

/// A session of tmux, as a list shows it.
struct TmuxSessionInfo: Equatable {
    var id: Int
    var name: String
    var windows: Int
    /// How many terminals show it.
    var viewers: Int

    static let format = "mint-session #{session_id} #{session_windows} #{session_attached} #{session_name}"

    init?(_ line: String) {
        let words = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
        guard words.count == 5, words[0] == "mint-session", let id = TmuxControl.id(words[1], "$"), let windows = Int(words[2]), let viewers = Int(words[3]) else { return nil }
        self.id = id
        self.windows = windows
        self.viewers = viewers
        name = TmuxControl.clean(String(words[4]))
    }

    func title(isHere: Bool) -> String {
        "\(name), \(windows) window\(windows == 1 ? "" : "s")" + (isHere ? ", shown here" : viewers > 0 ? ", open elsewhere" : "")
    }

    /// tmux gives other characters a meaning of their own, or changes them.
    static func isName(_ text: String) -> Bool { !text.isEmpty && text.count <= 100 && text.first != "-" && text.allSatisfy { $0.isLetter || $0.isNumber || " -_".contains($0) } }
}

/// Where tmux is asked for its sessions.
@MainActor
enum TmuxPlace {
    /// Mint shows one of them already.
    case tmux(TmuxSession)
    /// The prompt of a shell on this Mac.
    case mac(ShellLaunch)
    case server(ServerChannel)

    enum Answer: Equatable {
        case sessions([TmuxSessionInfo])
        case noTmux
        case silence
    }

    /// Homebrew's folders too: some have them only in the settings of shells one types in. No single
    /// quotes, no backslashes: it goes through shells of every kind.
    private static func script(_ command: String) -> String {
        "PATH=\"$PATH:/opt/homebrew/bin:/usr/local/bin\"; command -v tmux >/dev/null || { echo mint-no-tmux; exit; }; echo mint-tmux; \(command) 2>/dev/null"
    }

    private func run(_ command: String) async -> String? {
        switch self {
        case .tmux: return nil
        case .server(let channel): return await channel.runAtLogin(Self.script(command))
        case .mac(let launch):
            let answer = await ServerChannel.run(["-lc", "exec sh -c " + ServerChannel.quoted(Self.script(command))], program: launch.executable, environment: launch.environment, input: Data(), seconds: 10)
            return answer.map { String(decoding: $0.output, as: UTF8.self) }
        }
    }

    func sessions() async -> Answer {
        if case .tmux(let session) = self { return await withCheckedContinuation { done in session.sessions { done.resume(returning: .sessions($0)) } } }
        // A login shell may greet first.
        let lines = (await run("tmux list-sessions -F \"\(TmuxSessionInfo.format)\"") ?? "").split(whereSeparator: \.isNewline).map(String.init)
        if lines.contains("mint-no-tmux") { return .noTmux }
        return lines.contains("mint-tmux") ? .sessions(lines.compactMap(TmuxSessionInfo.init)) : .silence
    }

    /// Whether it is gone.
    func end(_ id: Int) async -> Bool {
        if case .tmux(let session) = self {
            session.end(session: id)
            return true
        }
        return await run("tmux kill-session -t \"\\$\(id)\" && echo mint-ended")?.contains("mint-ended") == true
    }
}

extension TerminalWindowController {
    /// Where the sessions of this pane's tmux are, or why they cannot be known.
    func tmuxPlace() -> (place: TmuxPlace?, problem: String) {
        if let running = tmux?.session ?? session.tmux { return (.tmux(running), "") }
        if session.isConnected {
            guard let channel = session.serverChannel else { return (nil, "This server cannot be asked for its sessions") }
            return (.server(channel), "")
        }
        guard let launch = makeLaunch?(nil) else { return (nil, "tmux cannot be asked here") }
        return (.mac(launch), "")
    }

    func showTmuxSessions() {
        let (place, problem) = tmuxPlace()
        guard let place else { return session.speaker.say(problem) }
        let show = inThisPane { (window: TerminalWindowController, answer: TmuxPlace.Answer) in window.show(answer, of: place) }
        Task { show(await place.sessions()) }
    }

    private func show(_ answer: TmuxPlace.Answer, of place: TmuxPlace) {
        switch answer {
        case .noTmux: session.speaker.say("tmux is not installed \(session.isConnected ? "on this server" : "on this Mac")")
        case .silence: session.speaker.say("tmux did not answer")
        case .sessions(let sessions) where sessions.isEmpty: askForTmuxSession(at: place, "There are no tmux sessions here yet.")
        case .sessions(let sessions):
            var here: Int?
            if case .tmux(let running) = place { here = running.id }
            ListPanel.show("tmux Sessions", sessions.map { $0.title(isHere: $0.id == here) }, over: window, actions: [
                .init(title: "Open", run: inThisPane { $0.openTmuxSession(sessions[$1].id, at: place) }),
                .init(title: "New Session...", run: inThisPane { window, _ in window.askForTmuxSession(at: place, "") }),
                .init(title: "End Session...", run: inThisPane { $0.askToEnd(sessions[$1], at: place) }),
            ])
        }
    }

    func openTmuxSession(_ id: Int, at place: TmuxPlace) {
        if case .tmux(let running) = place {
            if running.id == id { session.speaker.say("This session is shown already") } else { running.switchTo(id) }
        } else if let problem = session.run("tmux -CC attach-session -t '$\(id)'") {
            session.speaker.say(problem)
        }
    }

    private func askForTmuxSession(at place: TmuxPlace, _ detail: String) {
        TextPrompt.ask("Name of the new tmux session?", (detail + " Letters, digits, spaces, - and _.").trimmingCharacters(in: .whitespaces), button: "Create", over: window,
                       inThisPane { $0.startTmuxSession($1, at: place) })
    }

    func startTmuxSession(_ name: String?, at place: TmuxPlace) {
        guard let name = name?.trimmingCharacters(in: .whitespaces) else { return }
        guard TmuxSessionInfo.isName(name) else { return session.speaker.say("That cannot be the name of a session") }
        if case .tmux(let running) = place { return running.startSession(name) }
        if let problem = session.run("tmux -CC new-session -s \(ShellQuoting.escape(name))") { session.speaker.say(problem) }
    }

    private func askToEnd(_ info: TmuxSessionInfo, at place: TmuxPlace) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "End the tmux session \(info.name)?"
        alert.informativeText = "Everything that runs in its \(info.windows == 1 ? "window" : "\(info.windows) windows") ends."
        alert.addButton(withTitle: "End Session")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [speaker = session.speaker] in
            guard $0 == .alertFirstButtonReturn else { return }
            Task { speaker.say(await place.end(info.id) ? "\(info.name) ended" : "It could not be ended", interrupting: false) }
        }
    }
}
