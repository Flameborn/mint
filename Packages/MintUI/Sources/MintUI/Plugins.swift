import AppKit
import MintCore
import MintPlugins
import MintReader
import MintSpeech
import SwiftUI

/// Mint as plugins see it: the terminals by number, speech, dialogs over the terminal and commands in
/// the registry.
@MainActor
public final class PluginCenter: PluginHost {
    public let manager: PluginManager
    private let commands: MintCommands
    private let speaker: Speaker
    private let sounds: SoundPlayer
    private struct WeakSession { weak var value: TerminalSession? }
    private var sessions: [Int: WeakSession] = [:]
    /// The one the user was in last.
    private weak var front: TerminalSession?

    public init(manager: PluginManager, commands: MintCommands, speaker: Speaker, sounds: SoundPlayer) {
        self.manager = manager
        self.commands = commands
        self.speaker = speaker
        self.sounds = sounds
        manager.host = self
    }

    func add(_ session: TerminalSession) {
        sessions = sessions.filter { $0.value.value != nil }
        sessions[session.id] = WeakSession(value: session)
    }

    func cameToFront(_ session: TerminalSession) { front = session }

    private var frontSession: TerminalSession? {
        if let front, !front.hasEnded { return front }
        return sessions.values.compactMap(\.value).first { !$0.hasEnded }
    }

    public var frontTerminal: Int? { frontSession?.id }
    var openSessions: [TerminalSession] { sessions.values.compactMap(\.value).filter { !$0.hasEnded }.sorted { $0.id < $1.id } }
    public func terminal(_ id: Int) -> (any PluginTerminal)? { sessions[id]?.value.flatMap { $0.hasEnded ? nil : $0 } }
    public func say(_ text: String, interrupting: Bool) { speaker.say(text, interrupting: interrupting) }
    public func play(sound: String) { sounds.play(sound) }
    public func notify(_ title: String, _ text: String) { Notifier.post(title, text) }

    public var clipboardText: String? {
        get { NSPasteboard.general.string(forType: .string) }
        set {
            NSPasteboard.general.clearContents()
            if let newValue { NSPasteboard.general.setString(newValue, forType: .string) }
        }
    }

    public func listeningChanged() { for session in sessions.values { session.value?.pluginsChanged() } }

    // MARK: Commands

    static let menu = "Plugins"

    public func register(_ command: PluginCommand) -> [String] {
        var refused: [String] = []
        func chords(_ keys: [String], _ layer: KeyLayer) -> [KeyChord] {
            keys.compactMap { text in
                // A key that types something is the shell's; only the review layer has plain ones.
                guard let chord = KeyChord(parsing: text), layer == .review || !chord.types,
                      commands.command(using: chord, layer: layer, otherThan: CommandID(rawValue: command.id)) == nil else {
                    refused.append(text)
                    return nil
                }
                return chord
            }
        }
        let run = command.run
        commands.register(.init(CommandID(rawValue: command.id), command.title, menu: Self.menu, keys: chords(command.keys, .always),
                                review: chords(command.reviewKeys, .review)) { run($0.session.id) })
        return refused
    }

    public func unregister(_ commands: [String]) { for id in commands { self.commands.unregister(CommandID(rawValue: id)) } }

    // MARK: Dialogs

    public func ask(_ dialog: PluginDialog, terminal: Int?) async -> PluginDialogAnswer {
        let window = terminal.flatMap { sessions[$0]?.value }.flatMap { ($0.delegate as? NSWindowController)?.window } ?? NSApp.keyWindow
        func alert(_ message: String, _ detail: String, _ button: String) async -> PluginDialogAnswer {
            let alert = NSAlert()
            alert.messageText = message
            alert.informativeText = detail
            alert.addButton(withTitle: button)
            alert.addButton(withTitle: "Cancel")
            guard let window else { return await UpdateCoordinator.outsideTheQueue { alert.runModal() } == .alertFirstButtonReturn ? .confirmed : .cancelled }
            return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn ? .confirmed : .cancelled
        }
        switch dialog {
        case .text(let plugin, let message, let text):
            return await withCheckedContinuation { continuation in
                RunLoop.main.perform {
                    MainActor.assumeIsolated {
                        TextPrompt.ask(message, "Asked by the plugin \(plugin).", text: text, button: "OK", over: window) { continuation.resume(returning: $0.map { .text($0) } ?? .cancelled) }
                    }
                }
            }
        case .confirm(let plugin, let message, let button):
            return await alert(message, "Asked by the plugin \(plugin).", button)
        case .choose(let plugin, let message, let options):
            return await withCheckedContinuation { continuation in
                ListPanel.show("\(message), \(plugin)", options, over: window, onCancel: { continuation.resume(returning: .cancelled) },
                               actions: [.init(title: "Choose") { continuation.resume(returning: .chosen($0)) }])
            }
        case .permissions(let plugin, let permissions):
            return await alert("Turn on \(plugin)?", Self.explanation(permissions), "Turn On")
        }
    }

    static func explanation(_ permissions: [PluginPermission]) -> String {
        let all = "Every plugin can read what your terminals show and the clipboard, speak and ask you things."
        guard !permissions.isEmpty else { return all + " This one asks for nothing more. Turn it on only if you trust where it came from." }
        return all + " This one also wants to: " + permissions.map { $0.title.lowercased() }.joined(separator: "; ")
            + ". It does so without asking again. Turn it on only if you trust where it came from."
    }
}

private extension KeyChord {
    /// Without Cmd, Ctrl or Option this is a key for the shell; the keypad and function keys are free.
    var types: Bool {
        guard modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch key {
        case .function, .numpad: return false
        default: return true
        }
    }
}

extension TerminalSession: PluginTerminal {
    var pluginInfo: PluginTerminalInfo {
        PluginTerminalInfo(folder: localFolder, title: title, program: foregroundProgram ?? currentShell, command: runningCommand, isOnServer: isConnected)
    }

    var pluginScreen: [String] {
        var lines = engine.snapshot().rows.map(\.trimmedText)
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    var pluginOutput: [String] { engine.isAlternateScreen ? [] : review.outputOfLastCommand() }
    var pluginLine: String { engine.rows(review.position.row..<review.position.row + 1).first?.trimmedText ?? "" }

    var pluginInput: String {
        let line = InputLine(engine.snapshot())
        return line.isMarked ? line.text : ""
    }

    var pluginHistory: [PluginCommandRun] { history.map(\.forPlugins) }
}

extension TerminalSession.LastCommand {
    var forPlugins: PluginCommandRun { PluginCommandRun(command: command, status: status, seconds: seconds, folder: folder, plugin: plugin) }
}

/// Settings, Plugins: every plugin with a switch, what it may do, whether it runs or why not, and its log.
struct PluginSettingsView: View {
    let manager: PluginManager
    let guide: URL?
    @State private var shownLogs: Set<String> = []

    var body: some View {
        Form {
            Text("Plugins add commands, change how lines are read and react to output. They are off until you turn them on. Your own go in the Plugins folder.")
            HStack {
                Button("Open Plugins Folder") { NSWorkspace.shared.open(manager.folder) }
                Button("Look for Plugins") { manager.scan() }
                if let guide { Button("How to Write Plugins") { NSWorkspace.shared.open(guide) } }
            }
            if manager.entries.isEmpty { Text("No plugins") }
            ForEach(manager.entries) { entry in
                let title = entry.manifest.map { "\($0.name) \($0.version)" } ?? entry.name
                Section {
                    Switch(title, Binding(get: { entry.isEnabled }, set: { on in Task { await manager.setEnabled(entry.id, on) } }))
                        .disabled(entry.manifest == nil)
                    VStack(alignment: .leading, spacing: 4) {
                        if let description = entry.manifest?.description, !description.isEmpty { Text(description) }
                        Text(Self.status(entry)).foregroundStyle(Color.primary.opacity(0.85))
                    }
                    let isShown = shownLogs.contains(entry.id)
                    HStack {
                        Button("Reload") { Task { await manager.reload(entry.id) } }
                            .accessibilityLabel("Reload \(entry.name)")
                            .disabled(!entry.isEnabled)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.folder]) }
                            .accessibilityLabel("Show \(entry.name) in Finder")
                        Button(isShown ? "Hide Log" : "Show Log") { if isShown { shownLogs.remove(entry.id) } else { shownLogs.insert(entry.id) } }
                            .accessibilityLabel(isShown ? "Hide log of \(entry.name)" : "Show log of \(entry.name)")
                    }
                    if isShown {
                        let text = entry.log.isEmpty ? "Nothing logged yet" : entry.log.suffix(30).joined(separator: "\n")
                        Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .accessibilityLabel("Log of \(entry.name): \(text)")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { manager.scan() }
    }

    static func status(_ entry: PluginManager.Entry) -> String {
        var parts: [String] = []
        if let problem = entry.problem {
            parts.append("Problem: " + (problem.split(separator: "\n").first.map(String.init) ?? problem))
        } else {
            parts.append(entry.isLoaded ? "Running" : "Off")
        }
        if entry.isBundled { parts.append("Comes with Mint") }
        let wanted = entry.manifest?.wanted.sorted() ?? []
        if !wanted.isEmpty { parts.append((entry.isLoaded ? "May: " : "Asks to: ") + wanted.map { $0.title.lowercased() }.joined(separator: "; ")) }
        return parts.joined(separator: ". ")
    }
}
