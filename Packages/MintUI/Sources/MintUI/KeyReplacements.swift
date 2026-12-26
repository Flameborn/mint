import MintCore
import MintSpeech
import SwiftUI

/// Mint's own keys, those that send a command of the user, and those that programs get in another form.
struct KeysPage: View {
    let store: SettingsStore
    let commands: MintCommands
    private enum Part { case commands, sent, replacements }
    @State private var part = Part.commands

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Show", selection: $part) {
                Text("Keys of Mint's commands").tag(Part.commands)
                Text("Keys that send a command of yours").tag(Part.sent)
                Text("Keys sent to programs as something else").tag(Part.replacements)
            }
            .fixedSize()
            .padding([.top, .horizontal])
            switch part {
            case .commands: KeySettings(model: KeysModel(registry: commands)).padding()
            case .sent: SentCommandSettings(store: store, commands: commands)
            case .replacements: KeyReplacementSettings(store: store, commands: commands)
            }
        }
    }
}

struct KeyReplacementSettings: View {
    @Bindable var store: SettingsStore
    let commands: MintCommands

    static func title(_ rule: KeyReplacement) -> String {
        guard let key = rule.key else { return "New replacement" }
        let sent = rule.sendsText ? rule.text : rule.keys.map(\.description).joined(separator: ", ")
        return "\(key) sends \(sent.isEmpty ? "itself" : sent)" + (rule.program.isEmpty ? "" : ", in \(rule.program)") + (rule.isEnabled ? "" : ", off")
    }

    var body: some View {
        RuleList(name: "Replacement", rules: $store.value.keyReplacements, make: { KeyReplacement() }, title: Self.title) { $rule in
            Section("When you press") {
                Switch("On", $rule.isEnabled)
                LabeledContent("Key: \(rule.key?.description ?? "none yet")") {
                    KeyRecorder(title: "Record Key", label: "Record the key you press") {
                        rule.key = $0
                        Announcement.post("\($0)")
                    }
                    .frame(width: 180, height: 24)
                }
                if let key = rule.key, let command = commands.command(for: key, reviewing: false) {
                    Text("Mint uses \(key) for \(command.title), so programs do not get it. Take it from that command first.")
                }
                Field("Only in the program") { TextField("", text: $rule.program, prompt: Text("Any")) }
            }
            Section("The program gets") {
                Picker("Send", selection: $rule.sendsText) {
                    Text("Other keys").tag(false)
                    Text("Text").tag(true)
                }
                if rule.sendsText {
                    Field("Text") { TextField("", text: $rule.text, prompt: Text("\\e is Escape, \\r Return, \\t Tab, \\x01 Ctrl+A")) }
                    Text("Backslash e stands for Escape, backslash r for Return, backslash t for Tab, and backslash x with two digits for any other byte.").foregroundStyle(Color.primary.opacity(0.85))
                } else {
                    LabeledContent("Keys: \(rule.keys.isEmpty ? "none yet" : rule.keys.map(\.description).joined(separator: ", "))") {
                        KeyRecorder(title: "Add Key", label: "Add a key to send") {
                            rule.keys.append($0)
                            Announcement.post("Added \($0)")
                        }
                        .frame(width: 180, height: 24)
                    }
                    Button("Remove Last Key") {
                        guard let last = rule.keys.popLast() else { return }
                        Announcement.post("Removed \(last)")
                    }
                    .disabled(rule.keys.isEmpty)
                }
            }
        }
    }
}
