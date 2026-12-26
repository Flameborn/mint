import Foundation
import Observation

/// Who speaks the terminal while VoiceOver runs. Without VoiceOver it is always Mint's own voice.
public enum SpeechOutput: String, Codable, Sendable, CaseIterable {
    case mint, voiceOver
}

public enum KeyEcho: String, Codable, Sendable, CaseIterable {
    case none, characters, words, charactersAndWords
    public var speaksCharacters: Bool { self == .characters || self == .charactersAndWords }
    public var speaksWords: Bool { self == .words || self == .charactersAndWords }
}

public enum SymbolLevel: String, Codable, Sendable, CaseIterable {
    case none, some, all
}

/// Which Option keys act as Alt for the program; the others type characters.
public enum OptionAsAlt: String, Codable, Sendable, CaseIterable {
    case none, left, right, both
}

/// When other apps are kept from seeing the keys typed in Mint (macOS's secure event input).
public enum SecureKeyboardEntry: String, Codable, Sendable, CaseIterable {
    case off, passwords, always
}

public struct VoiceSettings: Codable, Sendable, Equatable {
    /// An AVSpeechSynthesisVoice identifier; nil is the system's voice for `language`.
    public var identifier: String?
    /// A BCP 47 language ("en-GB"); nil is the system's language.
    public var language: String?
    /// 0 to 1, as AVSpeechUtterance counts it (0.5 is the normal rate).
    public var rate: Double = 0.55
    /// 0.5 to 2.
    public var pitch: Double = 1
    /// 0 to 1.
    public var volume: Double = 1

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VoiceSettings()
        identifier = try? c.decodeIfPresent(String.self, forKey: .identifier)
        language = try? c.decodeIfPresent(String.self, forKey: .language)
        rate = ((try? c.decode(Double.self, forKey: .rate)) ?? d.rate).clamped(to: 0...1)
        pitch = ((try? c.decode(Double.self, forKey: .pitch)) ?? d.pitch).clamped(to: 0.5...2)
        volume = ((try? c.decode(Double.self, forKey: .volume)) ?? d.volume).clamped(to: 0...1)
    }
}

/// A language that Mint's voice changes to for lines that are in it.
public struct LanguageVoice: Codable, Sendable, Equatable, Identifiable {
    /// BCP 47 ("de-DE").
    public var language: String
    /// Its voice, rate, pitch and volume; without an identifier the system's voice for the language.
    public var settings: VoiceSettings
    public var id: String { language }

    /// Starts with the rate, pitch and volume of `usual`; from then on they are its own.
    public init(language: String, like usual: VoiceSettings = VoiceSettings()) {
        self.language = language
        settings = usual
        settings.identifier = nil
        settings.language = language
    }
}

/// What is being said. Each can have a voice of its own.
public enum SpeechRole: String, Codable, Sendable, CaseIterable {
    /// What programs print.
    case output
    /// Answers to keys: typing, moving and reviewing.
    case keys
    case prompt
    /// Mint's own words: exit statuses, what a command of Mint did, triggers.
    case message
}

/// How emoji in lines are read.
public enum EmojiReading: String, Codable, Sendable, CaseIterable {
    /// As the voice does it, in its language.
    case voice
    /// By their Unicode names, in English.
    case names
    case none
}

/// Whether a plugin is on, and the permissions it was given, by their names.
public struct PluginSetting: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var granted: [String]

    public init(enabled: Bool, granted: [String]) {
        self.enabled = enabled
        self.granted = granted
    }
}

/// What opens when Mint starts.
public enum LaunchWindows: String, Codable, Sendable, CaseIterable {
    case new, last
}

public struct MintSettings: Codable, Sendable, Equatable {
    // Voice
    public var speechOutput: SpeechOutput = .mint
    public var voice = VoiceSettings()
    /// Voices for single roles, by the role's name; the others use `voice`.
    public var voices: [String: VoiceSettings] = [:]
    /// Empty: everything is read by the usual voice.
    public var languageVoices: [LanguageVoice] = []
    public var pronunciations: [Pronunciation] = []
    // Reading
    public var speaksOutput = true
    public var keyEcho: KeyEcho = .characters
    public var symbols: SymbolLevel = .some
    /// Off, symbols are left out whatever level is chosen here, in a profile or for a program, and in code reading too.
    public var saysSymbols = true
    /// "=====" is read "5 equals".
    public var countsRepeatedSymbols = true
    public var emoji: EmojiReading = .voice
    /// All symbols, and how far lines are indented when that changes. A key or a program's rule turns it on.
    public var readsCode = false
    public var saysCapitals = true
    /// Follows the highlighted item of menus and lists by its colours.
    public var tracksHighlight = true
    /// The review cursor goes to the program's cursor whenever that moves. Off, it stays where it was put.
    public var tracksCursor = true
    public var speaksSuggestions = true
    /// How long typing has to pause before a suggestion is spoken, in seconds.
    public var suggestionDelay = 0.5
    /// Tab completions are a list that takes the arrow keys, Return and Escape.
    public var usesCompletionList = true
    /// How long after the completions appeared the list takes these keys, in seconds.
    public var completionDelay = 0.4
    /// How long the screen has to be quiet after a key before Mint reads what changed, in seconds.
    public var cursorDelay = 0.02
    public var keysStopSpeech = true
    /// Failed commands are spoken ("Exit status 1") when they end.
    public var speaksFailures = true
    // Terminal
    /// The shell's path; empty is the login shell.
    public var shell = ""
    public var fontName = "Menlo"
    public var fontSize = 14.0
    /// Fonts made for it draw some characters in a row as one, such as an arrow for "->".
    public var usesLigatures = false
    public var scrollbackLines = 50_000
    public var themeLight = TerminalTheme.standardLight.id
    public var themeDark = TerminalTheme.standardDark.id
    public var customThemes: [TerminalTheme] = []
    /// Text that has less contrast to what is behind it is drawn lighter or darker; 1 leaves all as it is.
    public var minimumContrast = 4.5
    public var launchWindows: LaunchWindows = .new
    /// When a command runs in any window.
    public var asksBeforeQuitting = true
    /// ssh takes Mint's shell scripts along, so that commands are told apart on servers too.
    public var setsUpServers = true
    public var optionAsAlt: OptionAsAlt = .left
    public var programsMaySetClipboard = true
    public var warnsOnUnsafePaste = true
    public var secureKeyboardEntry: SecureKeyboardEntry = .off
    /// The editor for files whose line is known: an ID of `Editors` in MintUI, "terminal", "custom", or empty.
    public var editor = ""
    /// For "terminal" and "custom", with {file} and {line}.
    public var editorCommand = ""
    // Rules
    /// Changes to `FeedbackEvent.standard`, by the event's name.
    public var feedback: [String: Feedback] = [:]
    /// A command is long from this many seconds.
    public var longCommand = 10.0
    public var progress: ProgressReading = .tenPercent
    public var colorReading: ColorReading = .none
    /// Which coloured lines are read in another pitch.
    public var colorPitch: ColorReading = .none
    public var programRules: [ProgramRule] = []
    /// What programs get instead of some keys.
    public var keyReplacements: [KeyReplacement] = []
    /// Commands of the user's own, sent with a key.
    public var sentCommands: [SentCommand] = []
    public var triggers: [Trigger] = []
    // Profiles
    public var profiles: [Profile] = []
    // Updates
    /// Asks GitHub at launch and once a day.
    public var checksForUpdates = true
    /// The version that was skipped.
    public var skippedUpdate: String?
    // Plugins
    /// By the plugin's id.
    public var plugins: [String: PluginSetting] = [:]
    // Keys
    public var keyBindings: [KeyBindingOverride] = []

    public init() {}

    /// Missing or unreadable fields keep their defaults, so settings survive updates both ways.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<MintSettings, T>, _ s: inout MintSettings) {
            if let value = try? c.decode(T.self, forKey: key) { s[keyPath: path] = value }
        }
        var s = MintSettings()
        read(.speechOutput, \.speechOutput, &s)
        read(.voice, \.voice, &s)
        read(.voices, \.voices, &s)
        read(.languageVoices, \.languageVoices, &s)
        read(.pronunciations, \.pronunciations, &s)
        read(.speaksOutput, \.speaksOutput, &s)
        read(.keyEcho, \.keyEcho, &s)
        read(.symbols, \.symbols, &s)
        read(.saysSymbols, \.saysSymbols, &s)
        read(.countsRepeatedSymbols, \.countsRepeatedSymbols, &s)
        read(.emoji, \.emoji, &s)
        read(.themeLight, \.themeLight, &s)
        read(.themeDark, \.themeDark, &s)
        read(.customThemes, \.customThemes, &s)
        read(.minimumContrast, \.minimumContrast, &s)
        read(.launchWindows, \.launchWindows, &s)
        read(.asksBeforeQuitting, \.asksBeforeQuitting, &s)
        read(.setsUpServers, \.setsUpServers, &s)
        read(.saysCapitals, \.saysCapitals, &s)
        read(.tracksHighlight, \.tracksHighlight, &s)
        read(.tracksCursor, \.tracksCursor, &s)
        read(.speaksSuggestions, \.speaksSuggestions, &s)
        read(.suggestionDelay, \.suggestionDelay, &s)
        read(.usesCompletionList, \.usesCompletionList, &s)
        read(.completionDelay, \.completionDelay, &s)
        read(.cursorDelay, \.cursorDelay, &s)
        read(.keysStopSpeech, \.keysStopSpeech, &s)
        read(.speaksFailures, \.speaksFailures, &s)
        read(.shell, \.shell, &s)
        read(.fontName, \.fontName, &s)
        read(.fontSize, \.fontSize, &s)
        read(.usesLigatures, \.usesLigatures, &s)
        read(.scrollbackLines, \.scrollbackLines, &s)
        read(.optionAsAlt, \.optionAsAlt, &s)
        read(.programsMaySetClipboard, \.programsMaySetClipboard, &s)
        read(.warnsOnUnsafePaste, \.warnsOnUnsafePaste, &s)
        read(.secureKeyboardEntry, \.secureKeyboardEntry, &s)
        read(.editor, \.editor, &s)
        read(.editorCommand, \.editorCommand, &s)
        read(.feedback, \.feedback, &s)
        read(.longCommand, \.longCommand, &s)
        read(.progress, \.progress, &s)
        read(.colorReading, \.colorReading, &s)
        read(.colorPitch, \.colorPitch, &s)
        read(.programRules, \.programRules, &s)
        read(.keyReplacements, \.keyReplacements, &s)
        read(.sentCommands, \.sentCommands, &s)
        read(.triggers, \.triggers, &s)
        read(.checksForUpdates, \.checksForUpdates, &s)
        read(.skippedUpdate, \.skippedUpdate, &s)
        read(.profiles, \.profiles, &s)
        read(.plugins, \.plugins, &s)
        read(.keyBindings, \.keyBindings, &s)
        s.suggestionDelay = s.suggestionDelay.clamped(to: 0.1...5)
        s.completionDelay = s.completionDelay.clamped(to: 0...3)
        s.cursorDelay = s.cursorDelay.clamped(to: 0.005...0.5)
        s.fontSize = s.fontSize.clamped(to: 6...96)
        s.minimumContrast = s.minimumContrast.clamped(to: 1...21)
        s.scrollbackLines = s.scrollbackLines.clamped(to: 0...10_000_000)
        self = s
    }
}

extension Comparable {
    public func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The settings, saved as JSON in the given defaults on every change.
@MainActor
@Observable
public final class SettingsStore {
    private static let key = "settings"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var observers: [() -> Void] = []

    public var value: MintSettings {
        didSet {
            guard value != oldValue else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.key) }
            for observer in observers { observer() }
        }
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        value = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(MintSettings.self, from: $0) } ?? MintSettings()
    }

    /// For AppKit code: called after each change, for as long as the store lives.
    public func onChange(_ observer: @escaping () -> Void) { observers.append(observer) }
}

extension MintSettings {
    /// What the key for punctuation switches. Turned on, something is said even if the level was "none".
    public var saysPunctuation: Bool {
        get { saysSymbols && symbols != .none }
        set {
            saysSymbols = newValue
            if newValue, symbols == .none { symbols = .some }
        }
    }
}
