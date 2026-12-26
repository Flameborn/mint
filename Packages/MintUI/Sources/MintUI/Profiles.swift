import AppKit
import MintCore
import MintSpeech
import SwiftUI

/// Each profile is a command, so it is in the menu and can have a key of its own.
@MainActor
public final class ProfileCommands {
    static let menu = "Profiles"
    private static let prefix = "profile."
    private let own: OwnCommands

    public init(commands: MintCommands) { own = OwnCommands(commands) }

    /// The profile that a command opens.
    public static func profile(_ id: CommandID) -> UUID? { id.rawValue.hasPrefix(prefix) ? UUID(uuidString: String(id.rawValue.dropFirst(prefix.count))) : nil }
    static func id(_ profile: Profile) -> CommandID { CommandID(rawValue: prefix + profile.id.uuidString) }

    public func update(_ profiles: [Profile]) {
        own.update(profiles.map { profile in
            .init(Self.id(profile), "Open \(profile.title)", menu: Self.menu) { $0.openProfile?(profile.id, $0.window) }
        })
    }
}

/// Commands made from a list in the settings. They come and go with it.
@MainActor
final class OwnCommands {
    private let commands: MintCommands
    private var shown: [MintCommands.Command] = []

    init(_ commands: MintCommands) { self.commands = commands }

    /// `run` must look up what it needs by the ID: only a new title or order registers again.
    func update(_ new: [MintCommands.Command]) {
        guard new.map(\.id) != shown.map(\.id) || new.map(\.title) != shown.map(\.title) else { return }
        let removed = shown.filter { old in !new.contains { $0.id == old.id } }
        for command in shown { commands.unregister(command.id) }
        shown = new
        for command in new { commands.register(command) }
        // A key taken from another command goes back to it.
        for command in removed where commands.hasChangedKeys(command.id) { commands.resetKeys(of: command.id) }
    }
}

extension TerminalWindowController {
    func showProfiles() {
        let profiles = settingsValue.profiles
        guard !profiles.isEmpty else { return session.speaker.say("There are no profiles yet. Add them in Settings, Profiles") }
        ListPanel.show("Profiles", profiles.map { profile in
            [profile.title, profile.command, profile.folder].filter { !$0.isEmpty }.joined(separator: ", ")
        }, over: window, actions: [
            .init(title: "Open in a Tab") { [weak self] in self?.openProfile?(profiles[$0].id, self?.window) },
            .init(title: "Open in a Window") { [weak self] in self?.openProfile?(profiles[$0].id, nil) },
        ])
    }
}

struct ProfileSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        RuleList(name: "Profile", rules: $store.value.profiles, make: { Profile() }, title: \.title) { $profile in
            Section("Starts with") {
                Field("Name") { TextField("", text: $profile.name, prompt: Text("Web server")) }
                Field("Folder") { TextField("", text: $profile.folder, prompt: Text("Your home folder")) }
                Button("Choose a Folder...") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    if panel.runModal() == .OK, let url = panel.url { profile.folder = url.path(percentEncoded: false) }
                }
                Field("Command to run") { TextField("", text: $profile.command, prompt: Text("None")) }
                Field("Path of the shell") { TextField("", text: $profile.shell, prompt: Text("As everywhere")) }
            }
            Section("Sounds like") {
                Picker("Voice", selection: $profile.voice) {
                    Text("As everywhere").tag(String?.none)
                    ForEach(SystemVoice.voices(language: nil)) { Text("\($0.name), \($0.language)").tag(String?.some($0.id)) }
                }
                Switch("Its own rate, pitch and volume", Binding(get: { profile.rate != nil || profile.pitch != nil || profile.volume != nil }, set: { on in
                    let usual = store.value.voice
                    profile.rate = on ? usual.rate : nil
                    profile.pitch = on ? usual.pitch : nil
                    profile.volume = on ? usual.volume : nil
                }))
                if profile.rate != nil || profile.pitch != nil || profile.volume != nil {
                    Level(title: "Rate", value: Binding(get: { profile.rate ?? store.value.voice.rate }, set: { profile.rate = $0 }), range: 0...1, step: 0.02, text: percent)
                    Level(title: "Pitch", value: Binding(get: { profile.pitch ?? store.value.voice.pitch }, set: { profile.pitch = $0 }), range: 0.5...2, step: 0.05, text: percent)
                    Level(title: "Volume", value: Binding(get: { profile.volume ?? store.value.voice.volume }, set: { profile.volume = $0 }), range: 0...1, step: 0.05, text: percent)
                }
                Picker("Read new output", selection: $profile.speaksOutput) {
                    Text("As everywhere").tag(Bool?.none)
                    Text("Yes").tag(Bool?.some(true))
                    Text("No").tag(Bool?.some(false))
                }
                Picker("Echo", selection: $profile.keyEcho) {
                    Text("As everywhere").tag(KeyEcho?.none)
                    Text("Nothing").tag(KeyEcho?.some(.none))
                    Text("Characters").tag(KeyEcho?.some(.characters))
                    Text("Words").tag(KeyEcho?.some(.words))
                    Text("Characters and words").tag(KeyEcho?.some(.charactersAndWords))
                }
                Picker("Read symbols", selection: $profile.symbols) {
                    Text("As everywhere").tag(SymbolLevel?.none)
                    Text("None").tag(SymbolLevel?.some(.none))
                    Text("Some, without punctuation").tag(SymbolLevel?.some(.some))
                    Text("All").tag(SymbolLevel?.some(.all))
                }
            }
            Section("Looks like") {
                theme("Colours while macOS is light", $profile.themeLight)
                theme("Colours while macOS is dark", $profile.themeDark)
                Switch("Its own text size", Binding(get: { profile.fontSize != nil }, set: { profile.fontSize = $0 ? store.value.fontSize : nil }))
                if profile.fontSize != nil {
                    Level(title: "Size", value: Binding(get: { profile.fontSize ?? 14 }, set: { profile.fontSize = $0 }), range: 8...48, step: 1) { "\(Int($0)) points" }
                }
            }
        }
    }

    private func theme(_ title: String, _ id: Binding<String?>) -> some View {
        // A theme that was removed is as everywhere.
        Picker(title, selection: Binding(get: { store.value.themes.contains { $0.id == id.wrappedValue } ? id.wrappedValue : nil }, set: { id.wrappedValue = $0 })) {
            Text("As everywhere").tag(String?.none)
            ForEach(store.value.themes) { Text($0.name).tag(String?.some($0.id)) }
        }
    }
}
