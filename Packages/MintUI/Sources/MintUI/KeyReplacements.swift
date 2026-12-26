import MintCore
import MintSpeech
import SwiftUI

/// Mint's own keys, and those that programs get in another form.
struct KeysPage: View {
    let store: SettingsStore
    let commands: MintCommands
    @State private var showsReplacements = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("Show", selection: $showsReplacements) {
                Text("Keys of Mint's commands").tag(false)
                Text("Keys sent to programs as something else").tag(true)
            }
            .fixedSize()
            .padding([.top, .horizontal])
            if showsReplacements { KeyReplacementSettings(store: store, commands: commands) } else { KeySettings(model: KeysModel(registry: commands)).padding() }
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
