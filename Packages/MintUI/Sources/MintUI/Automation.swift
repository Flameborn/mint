import AppKit
import MintCore
import MintPlugins
import MintReader

/// What Shortcuts and AppleScript can do with Mint. Terminals are named by number. Text goes to them the way
/// plugins send it, so it is refused in the same places: at password prompts and on a command line that is in use.
@MainActor
public final class Automation {
    public static var shared: Automation?

    public struct Problem: LocalizedError, CustomLocalizedStringResourceConvertible {
        public let text: String
        public init(_ text: String) { self.text = text }
        public var errorDescription: String? { text }
        public var localizedStringResource: LocalizedStringResource { "\(text)" }
    }

    public struct Result: Sendable {
        public var output: String
        public var status: Int?
    }

    /// What a new terminal is to be. The command of a profile runs only when no other is given.
    public struct NewTerminal {
        public var folder: String?
        public var profile: UUID?
        public var isTab = false
        public var command: String?
        /// A command follows, so that of the profile must not run.
        public var staysEmpty = false
        public init(folder: String? = nil, profile: UUID? = nil, isTab: Bool = false, command: String? = nil) {
            self.folder = folder
            self.profile = profile
            self.isTab = isTab
            self.command = command
        }
    }

    private let center: PluginCenter
    private let commands: MintCommands
    private let settings: SettingsStore
    private let openTerminal: (NewTerminal) -> TerminalWindowController?
    private let runInApp: (CommandID) -> Void

    public init(center: PluginCenter, commands: MintCommands, settings: SettingsStore, openTerminal: @escaping (NewTerminal) -> TerminalWindowController?, runInApp: @escaping (CommandID) -> Void) {
        self.center = center
        self.commands = commands
        self.settings = settings
        self.openTerminal = openTerminal
        self.runInApp = runInApp
    }

    // MARK: Terminals

    public var front: Int? { center.frontTerminal }
    var sessions: [TerminalSession] { center.openSessions }

    func session(_ id: Int?) throws -> TerminalSession {
        guard let id = id ?? front else { throw Problem("No terminal is open") }
        guard let session = sessions.first(where: { $0.id == id }) else { throw Problem("That terminal is closed") }
        return session
    }

    public var profiles: [(id: UUID, name: String)] { settings.value.profiles.map { ($0.id, $0.name) } }

    public func profile(named name: String) throws -> UUID {
        guard let found = profiles.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw Problem("There is no profile \(name)") }
        return found.id
    }

    @discardableResult
    public func open(_ new: NewTerminal) throws -> Int {
        var new = new
        if let folder = new.folder {
            let path = (folder as NSString).expandingTildeInPath
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else { throw Problem("There is no folder \(folder)") }
            new.folder = path
        }
        if let command = new.command { try check(command) }
        guard let window = openTerminal(new) else { throw Problem("The terminal could not be opened") }
        return window.session.id
    }

    private func check(_ command: String) throws {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { throw Problem("There is no command") }
        // A line end would run what follows, whatever asks for it by then.
        guard !command.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { throw Problem("The command must be one line without control characters") }
    }

    // MARK: Commands

    private static let name = "automation"

    /// Starts a command at the empty prompt of an open terminal.
    public func run(_ command: String, in id: Int?) throws {
        try check(command)
        if let problem = try session(id).pluginRun(command, by: Self.name, ended: nil) { throw Problem(problem) }
    }

    public func runAndWait(_ command: String, in id: Int?) async throws -> Result {
        try check(command)
        let session = try session(id)
        var problem: String?
        let run = await withCheckedContinuation { (done: CheckedContinuation<PluginCommandRun?, Never>) in
            problem = session.pluginRun(command, by: Self.name) { done.resume(returning: $0) }
            if problem != nil { done.resume(returning: nil) }
        }
        if let problem { throw Problem(problem) }
        guard let run else { throw Problem("The command did not start, or its terminal was closed") }
        return Result(output: (run.output ?? []).joined(separator: "\n"), status: run.status)
    }

    public func runAndWait(_ command: String, in new: NewTerminal) async throws -> Result {
        try check(command)
        var new = new
        new.command = nil
        new.staysEmpty = true
        let id = try open(new)
        for _ in 0..<100 {
            if try session(id).isAtMarkedPrompt { return try await runAndWait(command, in: id) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Problem("The shell does not tell Mint where its prompt is, so Mint cannot wait for the command")
    }

    /// Types without Return, or as an answer with Return to the program that runs.
    public func type(_ text: String, in id: Int?, submits: Bool) throws {
        let session = try session(id)
        if let problem = submits ? session.pluginAnswer(text) : session.pluginType(text) { throw Problem(problem) }
    }

    // MARK: Mint's own commands

    public var allCommands: [(id: String, title: String)] { commands.allCommands.map { ($0.id.rawValue, $0.title) } }

    /// By ID or title.
    public func perform(_ name: String) throws {
        guard let command = commands.allCommands.first(where: { $0.id.rawValue == name }) ?? commands.allCommands.first(where: { $0.title.caseInsensitiveCompare(name) == .orderedSame })
        else { throw Problem("Mint has no command \(name)") }
        let window = (try? session(nil))?.delegate as? TerminalWindowController
        guard window != nil || command.worksEverywhere else { throw Problem("No terminal is open") }
        // Not from here: a command may show a dialog, which would hold up everything until it is closed.
        let id = command.id
        RunLoop.main.perform { [weak self, weak window] in MainActor.assumeIsolated { self?.runNow(id, in: window) } }
    }

    private func runNow(_ id: CommandID, in window: TerminalWindowController?) {
        guard let command = commands.allCommands.first(where: { $0.id == id }) else { return }
        if let window { window.run(command) } else if command.worksEverywhere { runInApp(id) }
    }

    // MARK: What a terminal shows

    public enum Detail: String, Sendable, CaseIterable {
        case output, command, status, screen, folder, program, title
    }

    public func detail(_ detail: Detail, of id: Int?) throws -> String {
        let session = try session(id)
        return switch detail {
        case .output: session.pluginOutput.joined(separator: "\n")
        case .command: session.lastCommand?.command ?? ""
        case .status: session.lastCommand?.status.map(String.init) ?? ""
        case .screen: session.pluginScreen.joined(separator: "\n")
        case .folder: session.pluginInfo.folder ?? ""
        case .program: session.pluginInfo.program
        case .title: session.pluginInfo.title
        }
    }
}

extension TerminalSession {
    var isAtMarkedPrompt: Bool { InputLine(engine.snapshot()).isMarked && runningCommand == nil }
}
