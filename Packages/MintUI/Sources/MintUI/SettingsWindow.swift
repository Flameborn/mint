import AppKit
import MintCore
import MintSpeech
import MintTerminal
import SwiftUI

/// The settings: tabs of standard controls. Every change applies at once and is saved.
@MainActor
public final class SettingsWindowController: NSWindowController {
    public init(settings: SettingsStore, commands: MintCommands) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .segmentedControlOnTop
        func add(_ title: String, _ view: some View) {
            let host = NSHostingController(rootView: view)
            host.title = title
            host.view.setAccessibilityLabel(title)
            let item = NSTabViewItem(viewController: host)
            item.label = title
            tabs.addTabViewItem(item)
        }
        add("Voice", VoiceSettingsView(store: settings))
        add("Reading", ReadingSettingsView(store: settings))
        add("Sounds", SoundSettingsView(store: settings))
        add("Triggers", TriggerSettingsView(store: settings))
        add("Programs", ProgramSettingsView(store: settings))
        add("Editor", EditorSettingsView(store: settings))
        add("Terminal", TerminalSettingsView(store: settings))
        add("Keys", KeySettings(model: KeysModel(registry: commands)).padding())
        let window = SettingsNSWindow(contentViewController: tabs)
        window.title = "Settings"
        window.setAccessibilityIdentifier("settings")
        window.styleMask = [.titled, .closable, .resizable]
        window.setContentSize(NSSize(width: 760, height: 560))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

final class SettingsNSWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While a key is being recorded, every key goes to the recorder (Cmd+W too).
        if let recorder = firstResponder as? KeyRecorderView, recorder.isRecording { return recorder.performKeyEquivalent(with: event) }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}

/// A switch that VoiceOver reads in one stop (see `ControlLabel`).
struct Switch: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, _ isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) { ControlLabel(title) }.accessibilityLabel(title)
    }
}

/// A number with its unit in words: a stepper, which VoiceOver and the arrow keys change alike.
struct Level: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let text: (Double) -> String

    var body: some View {
        Stepper(value: $value, in: range, step: step) { ControlLabel("\(title): \(text(value))") }
            .accessibilityLabel(title)
            .accessibilityValue(text(value))
    }
}

/// A text field that has its name for VoiceOver too; a form shows the name only beside it.
struct Field<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        LabeledContent { content.labelsHidden().accessibilityLabel(title) } label: { ControlLabel(title) }
    }
}

func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) percent" }
private func milliseconds(_ value: Double) -> String { "\(Int((value * 1000).rounded())) ms" }

struct VoiceSettingsView: View {
    @Bindable var store: SettingsStore
    @State private var preview: SystemVoice?
    private let languages = SystemVoice.languages()

    var body: some View {
        Form {
            Picker("While VoiceOver runs, the terminal is read by", selection: $store.value.speechOutput) {
                Text("Mint's voice").tag(SpeechOutput.mint)
                Text("VoiceOver").tag(SpeechOutput.voiceOver)
            }
            Section("Mint's voice") {
                Picker("Language", selection: Binding(get: { store.value.voice.language }, set: {
                    store.value.voice.language = $0
                    // The voice speaks another language: use the new language's own.
                    store.value.voice.identifier = nil
                })) {
                    Text("System language").tag(String?.none)
                    ForEach(languages, id: \.code) { Text($0.name).tag(String?.some($0.code)) }
                }
                Picker("Voice", selection: $store.value.voice.identifier) {
                    Text("Default for the language").tag(String?.none)
                    ForEach(SystemVoice.voices(language: store.value.voice.language)) { voice in
                        Text(store.value.voice.language == nil ? "\(voice.name), \(voice.language)" : voice.name).tag(String?.some(voice.id))
                    }
                }
                Level(title: "Rate", value: $store.value.voice.rate, range: 0...1, step: 0.02, text: percent)
                Level(title: "Pitch", value: $store.value.voice.pitch, range: 0.5...2, step: 0.05, text: percent)
                Level(title: "Volume", value: $store.value.voice.volume, range: 0...1, step: 0.05, text: percent)
                Button("Try the Voice") {
                    preview?.stop()
                    preview = SystemVoice(settings: store.value.voice)
                    preview?.say("This is how Mint reads your terminal.")
                }
            }
            Text("More voices can be added in System Settings, Accessibility, Read and Speak.").foregroundStyle(Color.primary.opacity(0.85))
        }
        .formStyle(.grouped)
    }
}

struct ReadingSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        Form {
            Section("Output") {
                Switch("Read new output", $store.value.speaksOutput)
                Switch("Say the exit status of failed commands when the prompt does not", $store.value.speaksFailures)
                Switch("Follow the highlighted item of menus and lists", $store.value.tracksHighlight)
                Picker("Progress", selection: $store.value.progress) {
                    Text("Not told").tag(ProgressReading.none)
                    Text("Every ten percent").tag(ProgressReading.tenPercent)
                    Text("Rising tones").tag(ProgressReading.tones)
                    Text("The whole line every ten percent").tag(ProgressReading.lines)
                }
                Picker("Say the colour of lines", selection: $store.value.colorReading) {
                    Text("Never").tag(ColorReading.none)
                    Text("Red and yellow ones").tag(ColorReading.problems)
                    Text("All coloured ones").tag(ColorReading.all)
                }
            }
            Section("Typing") {
                Picker("Echo", selection: $store.value.keyEcho) {
                    Text("Nothing").tag(KeyEcho.none)
                    Text("Characters").tag(KeyEcho.characters)
                    Text("Words").tag(KeyEcho.words)
                    Text("Characters and words").tag(KeyEcho.charactersAndWords)
                }
                Switch("Say cap before capitals", $store.value.saysCapitals)
                Switch("Keys stop speech", $store.value.keysStopSpeech)
                Level(title: "Wait after a key before reading", value: $store.value.cursorDelay, range: 0.005...0.2, step: 0.005, text: milliseconds)
            }
            Section("Shell suggestions") {
                Switch("Read the command with its suggestion", $store.value.speaksSuggestions)
                Level(title: "After typing pauses for", value: $store.value.suggestionDelay, range: 0.1...3, step: 0.1, text: milliseconds)
            }
            Section("Tab completions") {
                Switch("Go through completions as a list with Up, Down, Return and Escape", $store.value.usesCompletionList)
                Level(title: "The list opens after", value: $store.value.completionDelay, range: 0...3, step: 0.1, text: milliseconds)
            }
            Section("Symbols") {
                Picker("Read symbols", selection: $store.value.symbols) {
                    Text("None").tag(SymbolLevel.none)
                    Text("Some, without punctuation").tag(SymbolLevel.some)
                    Text("All").tag(SymbolLevel.all)
                }
                Switch("Count repeated symbols", $store.value.countsRepeatedSymbols)
            }
        }
        .formStyle(.grouped)
    }
}

struct TerminalSettingsView: View {
    private enum Shell: Hashable {
        /// Empty for the login shell.
        case path(String)
        case custom
    }

    @Bindable var store: SettingsStore
    @State private var isCustomShell: Bool
    private let shells = ShellLaunch.registeredShells

    init(store: SettingsStore) {
        self.store = store
        let shell = store.value.shell
        _isCustomShell = State(initialValue: !shell.isEmpty && !ShellLaunch.registeredShells.contains(shell))
    }

    private let fonts = (NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []).filter { !$0.hasPrefix(".") }

    var body: some View {
        Form {
            Section("Shell") {
                Picker("Shell", selection: Binding(get: { isCustomShell ? Shell.custom : .path(store.value.shell) }, set: {
                    // Custom starts from the shell in use, to be changed.
                    isCustomShell = $0 == .custom
                    if case .path(let path) = $0 { store.value.shell = path }
                })) {
                    Text("Login shell, \(ShellLaunch.loginShell)").tag(Shell.path(""))
                    ForEach(shells, id: \.self) { Text($0).tag(Shell.path($0)) }
                    Text("Custom").tag(Shell.custom)
                }
                if isCustomShell {
                    Field("Path of the shell") { TextField("", text: $store.value.shell, prompt: Text("/opt/homebrew/bin/fish")) }
                }
                Text(isCustomShell ? "The full path. New windows use it." : "New windows use it.").foregroundStyle(Color.primary.opacity(0.85))
                Picker("Option key", selection: $store.value.optionAsAlt) {
                    Text("Left is Alt, right types characters").tag(OptionAsAlt.left)
                    Text("Right is Alt, left types characters").tag(OptionAsAlt.right)
                    Text("Both are Alt").tag(OptionAsAlt.both)
                    Text("Both type characters").tag(OptionAsAlt.none)
                }
                Field("Lines of scrollback") {
                    TextField("", value: Binding(get: { store.value.scrollbackLines },
                                                 set: { store.value.scrollbackLines = $0.clamped(to: 0...10_000_000) }), format: .number)
                }
            }
            Section("Text") {
                Picker("Font", selection: $store.value.fontName) {
                    if !fonts.contains(store.value.fontName) { Text(store.value.fontName).tag(store.value.fontName) }
                    ForEach(fonts, id: \.self) { Text($0).tag($0) }
                }
                Level(title: "Size", value: $store.value.fontSize, range: 8...48, step: 1) { "\(Int($0)) points" }
            }
            Section("Security") {
                Picker("Secure keyboard entry", selection: $store.value.secureKeyboardEntry) {
                    Text("Off").tag(SecureKeyboardEntry.off)
                    Text("At password prompts").tag(SecureKeyboardEntry.passwords)
                    Text("Always").tag(SecureKeyboardEntry.always)
                }
                Text("Keeps other apps from seeing what you type while a terminal is in front. Global keys of other apps may not work meanwhile.")
                    .foregroundStyle(Color.primary.opacity(0.85))
                Switch("Programs may put text on the clipboard", $store.value.programsMaySetClipboard)
                Switch("Ask before pasting text that can run commands", $store.value.warnsOnUnsafePaste)
            }
        }
        .formStyle(.grouped)
    }
}

struct EditorSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        Form {
            Picker("Open files at a line in", selection: Binding(get: { store.value.editor }, set: {
                store.value.editor = $0
                if $0 == Editors.inTerminal, store.value.editorCommand.isEmpty { store.value.editorCommand = "vim +{line} {file}" }
            })) {
                Text("No editor").tag("")
                ForEach(Editors.all.filter { Editors.url($0) != nil || $0.id == store.value.editor }) { Text($0.name).tag($0.id) }
                Text("A command in the terminal").tag(Editors.inTerminal)
                Text("Another command").tag(Editors.custom)
            }
            if [Editors.inTerminal, Editors.custom].contains(store.value.editor) {
                Field("Command of the editor") { TextField("", text: $store.value.editorCommand, prompt: Text(verbatim: "vim +{line} {file}")) }
            }
            Text(verbatim: "For places such as main.c:12 in the output. {file} and {line} are filled in. Other files open in their default app.")
                .foregroundStyle(Color.primary.opacity(0.85))
        }
        .formStyle(.grouped)
    }
}
