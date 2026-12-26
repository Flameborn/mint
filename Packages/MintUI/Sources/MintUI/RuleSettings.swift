import AppKit
import MintCore
import MintReader
import MintSpeech
import SwiftUI
import UniformTypeIdentifiers

/// A sound: none, the alert, one of macOS's, or a file.
struct SoundPicker: View {
    let title: String
    /// What VoiceOver says, where the title alone does not tell pickers apart.
    var spoken: String?
    @Binding var sound: String
    @State private var player = SoundPlayer()
    private let names = SoundPlayer.names()
    private static let choose = "choose"

    var body: some View {
        Picker(selection: Binding(get: { sound }, set: { choice in
            if choice == Self.choose { chooseFile() } else {
                sound = choice
                player.play(choice)
            }
        })) {
            Text("None").tag("")
            Text("Alert sound").tag(Feedback.alert)
            ForEach(names, id: \.self) { Text($0).tag($0) }
            if sound.hasPrefix("/") { Text((sound as NSString).lastPathComponent).tag(sound) }
            Text("Choose a File...").tag(Self.choose)
        } label: { ControlLabel(title) }
            .accessibilityLabel(spoken ?? title)
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        if panel.runModal() == .OK, let url = panel.url {
            sound = url.path
            player.play(sound)
        }
    }
}

struct SoundSettingsView: View {
    @Bindable var store: SettingsStore

    private func feedback(_ event: FeedbackEvent) -> Binding<Feedback> {
        Binding(get: { store.value.feedback(event) }, set: { store.value.feedback[event.rawValue] = $0 == event.standard ? nil : $0 })
    }

    var body: some View {
        Form {
            ForEach(FeedbackEvent.allCases, id: \.self) { event in
                Section(event.title) {
                    SoundPicker(title: "Sound", spoken: "\(event.title), sound", sound: feedback(event).sound)
                    Field("Words", spoken: "\(event.title), words") { TextField("", text: feedback(event).text, prompt: Text("Nothing is said")) }
                    if event == .longCommand {
                        Level(title: "A command is long from", value: $store.value.longCommand, range: 5...600, step: 5) { "\(Int($0)) seconds" }
                    }
                }
            }
            Text("The words may hold {command}, {status} and {duration}.").foregroundStyle(Color.primary.opacity(0.85))
        }
        .formStyle(.grouped)
    }
}

/// A list on top, what the chosen entry holds below, and buttons to add and remove.
private struct RuleList<Rule: Identifiable & Equatable, Details: View>: View where Rule.ID == UUID {
    let name: String
    @Binding var rules: [Rule]
    let make: () -> Rule
    let title: (Rule) -> String
    @ViewBuilder let details: (Binding<Rule>) -> Details
    @State private var selection: UUID?

    var body: some View {
        VStack(alignment: .leading) {
            List(rules, selection: $selection) { Text(title($0)) }
                .frame(minHeight: 110, maxHeight: 150)
                .accessibilityLabel(name + "s")
            HStack {
                Button("Add \(name)") {
                    let new = make()
                    rules.append(new)
                    selection = new.id
                }
                Button("Remove \(name)") {
                    guard let index = rules.firstIndex(where: { $0.id == selection }) else { return }
                    rules.remove(at: index)
                    selection = rules.isEmpty ? nil : rules[min(index, rules.count - 1)].id
                }
                .disabled(!rules.contains { $0.id == selection })
            }
            if let rule = rules.first(where: { $0.id == selection }) {
                // By identity: the binding must not reach past the end while a rule is removed.
                Form {
                    details(Binding(get: { rules.first { $0.id == rule.id } ?? rule }, set: { new in
                        if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index] = new }
                    }))
                }
                .formStyle(.grouped)
            } else {
                Text(rules.isEmpty ? "There are none yet." : "Choose one to change it.").foregroundStyle(Color.primary.opacity(0.85))
                Spacer()
            }
        }
        .padding()
        .onAppear { if selection == nil { selection = rules.first?.id } }
    }
}

struct TriggerSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        RuleList(name: "Trigger", rules: $store.value.triggers, make: { Trigger() }, title: { trigger in
            let name = trigger.name.isEmpty ? trigger.pattern : trigger.name
            return (name.isEmpty ? "New trigger" : name) + (trigger.isEnabled ? "" : ", off")
        }) { $trigger in
            Section("When a program prints") {
                Switch("On", $trigger.isEnabled)
                Field("Name") { TextField("", text: $trigger.name) }
                Field("Text or pattern") { TextField("", text: $trigger.pattern) }
                Switch("It is a regular expression", $trigger.isRegex)
                if TriggerSet.regex(trigger) == nil { Text("This is not a valid regular expression, so the trigger does nothing.") }
                Switch("Upper and lower case are the same", $trigger.ignoresCase)
                Field("Only in the program") { TextField("", text: $trigger.program, prompt: Text("Any")) }
                Picker("Only in the colour", selection: $trigger.color) {
                    Text("Any").tag("")
                    ForEach(["red", "yellow", "green", "blue", "cyan", "magenta", "orange", "grey"], id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            Section("Do this") {
                SoundPicker(title: "Play", sound: $trigger.sound)
                Field("Say instead of the line") { TextField("", text: $trigger.speaks, prompt: Text("$0 is what matched, $1 the first group")) }
                Switch("Do not read the line", $trigger.silences)
                Switch("Show a notification", $trigger.notifies)
                Switch("Mark the line, to jump to with M while reviewing", $trigger.marks)
                Field("Type, after asking") { TextField("", text: $trigger.types, prompt: Text("Nothing")) }
            }
        }
    }
}

struct ProgramSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        RuleList(name: "Program", rules: $store.value.programRules, make: { ProgramRule() }, title: { $0.program.isEmpty ? "New program" : $0.program }) { $rule in
            Field("Program") { TextField("", text: $rule.program, prompt: Text("vim")) }
            choice("Read new output", $rule.speaksOutput)
            choice("Follow the highlighted item", $rule.tracksHighlight)
            choice("Code reading: all symbols and indentation", $rule.readsCode)
            Picker("Echo", selection: $rule.keyEcho) {
                Text("As everywhere").tag(KeyEcho?.none)
                Text("Nothing").tag(KeyEcho?.some(.none))
                Text("Characters").tag(KeyEcho?.some(.characters))
                Text("Words").tag(KeyEcho?.some(.words))
                Text("Characters and words").tag(KeyEcho?.some(.charactersAndWords))
            }
            Picker("Read symbols", selection: $rule.symbols) {
                Text("As everywhere").tag(SymbolLevel?.none)
                Text("None").tag(SymbolLevel?.some(.none))
                Text("Some, without punctuation").tag(SymbolLevel?.some(.some))
                Text("All").tag(SymbolLevel?.some(.all))
            }
        }
    }

    private func choice(_ title: String, _ value: Binding<Bool?>) -> some View {
        Picker(title, selection: value) {
            Text("As everywhere").tag(Bool?.none)
            Text("Yes").tag(Bool?.some(true))
            Text("No").tag(Bool?.some(false))
        }
    }
}

struct PronunciationSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        RuleList(name: "Word", rules: $store.value.pronunciations, make: { Pronunciation() }, title: { word in
            word.text.isEmpty ? "New word" : "\(word.text), \(word.spoken.isEmpty ? "not said" : word.spoken)"
        }) { $word in
            Field("Text on the screen") { TextField("", text: $word.text, prompt: Text("kubectl")) }
            Field("Say") { TextField("", text: $word.spoken, prompt: Text("Nothing is said")) }
            Switch("Only as a whole word", $word.isWholeWord)
            Switch("Upper and lower case are the same", $word.ignoresCase)
        }
    }
}
