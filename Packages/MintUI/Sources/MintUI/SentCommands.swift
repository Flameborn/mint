import AppKit
import MintCore
import SwiftUI

/// The user's own commands, each a command of Mint, so it is in the menu and can have a key.
@MainActor
public final class SentCommands {
    static let menu = "My Commands"
    private let own: OwnCommands

    public init(commands: MintCommands) { own = OwnCommands(commands) }

    static func id(_ command: SentCommand) -> CommandID { CommandID(rawValue: "send." + command.id.uuidString) }

    public func update(_ sent: [SentCommand]) {
        own.update(sent.map { command in
            .init(Self.id(command), "Send \(command.title)", menu: Self.menu) { $0.send(command.id) }
        })
    }
}

extension TerminalWindowController {
    func send(_ id: UUID) {
        // A key that is held down must not run it again and again.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        guard let command = settingsValue.sentCommands.first(where: { $0.id == id }) else { return }
        if let problem = session.send(command) { session.speaker.say(problem) }
    }
}

struct SentCommandSettings: View {
    @Bindable var store: SettingsStore
    let commands: MintCommands

    static func title(_ command: SentCommand, _ commands: MintCommands) -> String {
        let keys = commands.chords(for: SentCommands.id(command), layer: .always).map(\.description).joined(separator: ", ")
        return "\(command.title), \(keys.isEmpty ? "no key" : keys)"
    }

    var body: some View {
        RuleList(name: "Command", rules: $store.value.sentCommands, make: { SentCommand() }, title: { Self.title($0, commands) }) { $command in
            Section("Sends") {
                Field("Command") { TextField("", text: $command.text, prompt: Text("git status")) }
                Field("Name") { TextField("", text: $command.name, prompt: Text("Optional")) }
                Switch("Also send it to a program that is running", $command.alsoToPrograms)
                Text("Return is sent after the command. At the prompt it is sent only when nothing is typed there yet, and never where a password is asked for.")
                    .foregroundStyle(Color.primary.opacity(0.85))
            }
            Section("Key") {
                OwnCommandKeys(commands, SentCommands.id(command)).id(command.id)
            }
        }
    }
}

/// The keys of one command, where the command itself is made.
private struct OwnCommandKeys: View {
    @State private var model: KeysModel

    init(_ commands: MintCommands, _ id: CommandID) {
        let model = KeysModel(registry: commands)
        model.selection = id
        _model = State(initialValue: model)
    }

    var body: some View {
        if let command = model.selected { CommandKeys(model: model, command: command) }
    }
}
