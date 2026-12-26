import AppKit
import MintCore
import MintPlugins
import MintSpeech
import MintTerminal
import SwiftUI

/// The settings: a sidebar of categories and the standard controls of the chosen one, as in Basil.
/// Every change applies at once and is saved.
@MainActor
public final class SettingsWindowController: NSWindowController {
    let sidebar: SettingsSidebar

    public init(settings: SettingsStore, commands: MintCommands, plugins: PluginManager? = nil, pluginGuide: URL? = nil) {
        var pages: [SettingsPage] = []
        func add(_ title: String, _ view: some View) { pages.append(SettingsPage(title: title, view: AnyView(view))) }
        add("Voice", VoiceSettingsView(store: settings))
        add("Reading", ReadingSettingsView(store: settings))
        add("Words", PronunciationSettingsView(store: settings))
        add("Sounds", SoundSettingsView(store: settings))
        add("Triggers", TriggerSettingsView(store: settings))
        add("Profiles", ProfileSettingsView(store: settings))
        add("Programs", ProgramSettingsView(store: settings))
        add("Editor", EditorSettingsView(store: settings))
        add("Look", LookSettingsView(store: settings))
        add("Terminal", TerminalSettingsView(store: settings))
        add("Keys", KeysPage(store: settings, commands: commands))
        if let plugins { add("Plugins", PluginSettingsView(manager: plugins, guide: pluginGuide)) }

        let choice = SettingsChoice(pages: pages)
        sidebar = SettingsSidebar(choice: choice)
        let split = NSSplitViewController()
        split.splitView.isVertical = true
        split.splitView.dividerStyle = .thin
        // Neither the split view nor the hosting view is a group for VoiceOver: the list and the
        // chosen page are right in the window.
        split.splitView.setAccessibilityElement(false)
        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        side.minimumThickness = 160
        side.maximumThickness = 260
        side.canCollapse = false
        side.holdingPriority = .init(260)
        split.addSplitViewItem(side)
        split.addSplitViewItem(NSSplitViewItem(viewController: UngroupedHostingController(rootView: ChosenSettings(choice: choice))))

        let window = SettingsNSWindow(contentViewController: split)
        window.title = "Settings"
        window.setAccessibilityIdentifier("settings")
        window.styleMask = [.titled, .closable, .resizable]
        window.contentMinSize = NSSize(width: 860, height: 440)
        window.setContentSize(NSSize(width: 960, height: 600))
        window.isReleasedWhenClosed = false
        window.initialFirstResponder = sidebar.table
        window.autorecalculatesKeyViewLoop = true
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
    @State private var role = SpeechRole.output
    @State private var preview: SystemVoice?
    private let languages = SystemVoice.languages()
    private let detectable = SystemVoice.detectableLanguages()

    private func name(_ code: String) -> String { languages.first { $0.code == code }?.name ?? code }

    /// The voice that is being changed: programs' output has the main one, which the others use too
    /// until they get their own.
    private var voice: Binding<VoiceSettings> {
        Binding(get: { role == .output ? store.value.voice : store.value.voices[role.rawValue] ?? store.value.voice }, set: {
            if role == .output { store.value.voice = $0 } else { store.value.voices[role.rawValue] = $0 }
        })
    }

    private var hasOwnVoice: Binding<Bool> {
        Binding(get: { store.value.voices[role.rawValue] != nil }, set: { store.value.voices[role.rawValue] = $0 ? store.value.voice : nil })
    }

    /// By identity: a binding by place would reach past the end while a language is removed.
    private func settings(_ language: String) -> Binding<VoiceSettings> {
        Binding(get: { store.value.languageVoices.first { $0.language == language }?.settings ?? VoiceSettings() }, set: { new in
            if let index = store.value.languageVoices.firstIndex(where: { $0.language == language }) { store.value.languageVoices[index].settings = new }
        })
    }

    @ViewBuilder private func sound(_ voice: Binding<VoiceSettings>, sample: String = "This is how Mint reads your terminal.") -> some View {
        Level(title: "Rate", value: voice.rate, range: 0...1, step: 0.02, text: percent)
        Level(title: "Pitch", value: voice.pitch, range: 0.5...2, step: 0.05, text: percent)
        Level(title: "Volume", value: voice.volume, range: 0...1, step: 0.05, text: percent)
        Button("Try the Voice") {
            preview?.stop()
            preview = SystemVoice(settings: voice.wrappedValue)
            preview?.say(SpeechItem(sample))
        }
    }

    var body: some View {
        Form {
            Picker("While VoiceOver runs, the terminal is read by", selection: $store.value.speechOutput) {
                Text("Mint's voice").tag(SpeechOutput.mint)
                Text("VoiceOver").tag(SpeechOutput.voiceOver)
            }
            Section("Mint's voice") {
                Picker("Voice for", selection: $role) {
                    Text("Everything without its own").tag(SpeechRole.output)
                    Text("Typing and reviewing").tag(SpeechRole.keys)
                    Text("Prompts").tag(SpeechRole.prompt)
                    Text("Mint's own messages").tag(SpeechRole.message)
                }
                if role != .output { Switch("It has its own voice", hasOwnVoice) }
                if role == .output || hasOwnVoice.wrappedValue {
                    Picker("Language", selection: Binding(get: { voice.wrappedValue.language }, set: {
                        voice.wrappedValue.language = $0
                        // The voice speaks another language: use the new language's own.
                        voice.wrappedValue.identifier = nil
                    })) {
                        Text("System language").tag(String?.none)
                        ForEach(languages, id: \.code) { Text($0.name).tag(String?.some($0.code)) }
                    }
                    Picker("Voice", selection: voice.identifier) {
                        Text("Default for the language").tag(String?.none)
                        ForEach(SystemVoice.voices(language: voice.wrappedValue.language)) { choice in
                            Text(voice.wrappedValue.language == nil ? "\(choice.name), \(choice.language)" : choice.name).tag(String?.some(choice.id))
                        }
                    }
                    sound(voice)
                }
            }
            Section("Other languages") {
                Picker("Add a language", selection: Binding(get: { "" }, set: { if !$0.isEmpty { store.value.languageVoices.append(LanguageVoice(language: $0, like: store.value.voice)) } })) {
                    Text("Choose").tag("")
                    ForEach(detectable.filter { language in !store.value.languageVoices.contains { $0.language == language.code } }, id: \.code) { Text($0.name).tag($0.code) }
                }
                Text("Mint's voice changes for lines in one of these languages. Short lines, and lines it is not sure of, keep the usual voice.").foregroundStyle(Color.primary.opacity(0.85))
            }
            ForEach(store.value.languageVoices) { choice in
                let name = name(choice.language), own = settings(choice.language)
                Section(name) {
                    Picker("Voice", selection: own.identifier) {
                        Text("Default for the language").tag(String?.none)
                        ForEach(SystemVoice.voices(language: choice.language)) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    // The language's own name for itself: a text that every voice can say.
                    sound(own, sample: Locale(identifier: choice.language).localizedString(forIdentifier: choice.language) ?? name)
                    Button("Remove \(name)") { store.value.languageVoices.removeAll { $0.language == choice.language } }
                }
            }
            Text("More voices can be added in System Settings, Accessibility, Read and Speak.").foregroundStyle(Color.primary.opacity(0.85))
        }
        .settingsForm()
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
                Picker("Another pitch for coloured lines", selection: $store.value.colorPitch) {
                    Text("Never").tag(ColorReading.none)
                    Text("Red and yellow ones").tag(ColorReading.problems)
                    Text("All coloured ones").tag(ColorReading.all)
                }
                Picker("Say the colour of lines", selection: $store.value.colorReading) {
                    Text("Never").tag(ColorReading.none)
                    Text("Red and yellow ones").tag(ColorReading.problems)
                    Text("All coloured ones").tag(ColorReading.all)
                }
            }
            Section("Reviewing") {
                Switch("The review cursor follows the cursor", $store.value.tracksCursor)
                Text("Off, it stays where you put it while you type and programs print.").foregroundStyle(Color.primary.opacity(0.85))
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
                Switch("Say punctuation and symbols", $store.value.saysPunctuation)
                Text("Off, they are left out everywhere, also in code reading. Single characters are still named as you type and review.").foregroundStyle(Color.primary.opacity(0.85))
                Picker("Read symbols", selection: $store.value.symbols) {
                    Text("None").tag(SymbolLevel.none)
                    Text("Some, without punctuation").tag(SymbolLevel.some)
                    Text("All").tag(SymbolLevel.all)
                }
                Switch("Count repeated symbols", $store.value.countsRepeatedSymbols)
                Picker("Read emoji", selection: $store.value.emoji) {
                    Text("As the voice does").tag(EmojiReading.voice)
                    Text("By name, repeated ones counted").tag(EmojiReading.names)
                    Text("Not at all").tag(EmojiReading.none)
                }
            }
        }
        .settingsForm()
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
                Picker("When Mint starts, open", selection: $store.value.launchWindows) {
                    Text("A new window").tag(LaunchWindows.new)
                    Text("The windows and tabs of last time, in their folders").tag(LaunchWindows.last)
                }
                Switch("Ask before quitting while a command runs", $store.value.asksBeforeQuitting)
                Switch("Tell commands and exit statuses apart on servers (ssh) and in tmux", $store.value.setsUpServers)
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
            Section("Updates") {
                Switch("Check for updates of Mint automatically", $store.value.checksForUpdates)
                Text("At launch and once a day, Mint asks GitHub for its newest version. Nothing is installed without asking you.")
                    .foregroundStyle(Color.primary.opacity(0.85))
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
        .settingsForm()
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
        .settingsForm()
    }
}

struct LookSettingsView: View {
    @Bindable var store: SettingsStore
    @State private var problem = ""
    private let fonts = (NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []).filter { !$0.hasPrefix(".") }


    var body: some View {
        Form {
            Section("Colours") {
                picker("While macOS is light", $store.value.themeLight, or: .standardLight)
                picker("While macOS is dark", $store.value.themeDark, or: .standardDark)
                Picker("Contrast of text", selection: $store.value.minimumContrast) {
                    Text("As programs choose").tag(1.0)
                    Text("At least 3 to 1").tag(3.0)
                    Text("At least 4.5 to 1").tag(4.5)
                    Text("At least 7 to 1").tag(7.0)
                    if ![1, 3, 4.5, 7].contains(store.value.minimumContrast) { Text("At least \(store.value.minimumContrast.formatted()) to 1").tag(store.value.minimumContrast) }
                }
                Button("Add Colours from an iTerm2 File...") { addColors() }
                ForEach(store.value.customThemes) { theme in
                    Button("Remove \(theme.name)") { store.value.customThemes.removeAll { $0.id == theme.id } }
                }
                if !problem.isEmpty { Text(problem) }
            }
            Section("Text") {
                Picker("Font", selection: $store.value.fontName) {
                    if !fonts.contains(store.value.fontName) { Text(store.value.fontName).tag(store.value.fontName) }
                    ForEach(fonts, id: \.self) { Text($0).tag($0) }
                }
                Level(title: "Size", value: $store.value.fontSize, range: 8...48, step: 1) { "\(Int($0)) points" }
                Switch("Join characters, such as an arrow for ->, if the font can (ligatures)", $store.value.usesLigatures)
            }
        }
        .settingsForm()
    }

    private func picker(_ title: String, _ id: Binding<String>, or standard: TerminalTheme) -> some View {
        // A theme that was removed leaves its place to Mint's own.
        Picker(title, selection: Binding(get: { store.value.themes.contains { $0.id == id.wrappedValue } ? id.wrappedValue : standard.id }, set: { id.wrappedValue = $0 })) {
            ForEach(store.value.themes) { Text($0.name).tag($0.id) }
        }
    }

    private func addColors() {
        let panel = NSOpenPanel()
        panel.message = "Choose a colour file of iTerm2 (.itermcolors)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), let theme = TerminalTheme(iTerm: data, name: url.deletingPathExtension().lastPathComponent) else {
            problem = "\(url.lastPathComponent) is not a colour file of iTerm2."
            return
        }
        problem = ""
        store.value.customThemes.append(theme)
    }
}
