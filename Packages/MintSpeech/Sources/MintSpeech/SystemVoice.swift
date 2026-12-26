import AVFoundation
import MintCore

/// Mint's own voice: any voice installed in macOS, through AVSpeechSynthesizer.
@MainActor
public final class SystemVoice: NSObject, Voice {
    public var onFinish: (() -> Void)?
    /// For every role without settings of its own.
    public var settings: VoiceSettings { didSet { if settings != oldValue { found = [:] } } }
    public var roles: [SpeechRole: VoiceSettings] { didSet { if roles != oldValue { found = [:] } } }
    /// Lines in one of these get its voice.
    public var languages: [LanguageVoice] = [] {
        didSet {
            guard languages != oldValue else { return }
            foundLanguages = [:]
            // The first use loads macOS's model, which should not hold up a line.
            if !languages.isEmpty { _ = detector.language(of: "This loads the model", main: "en", others: languages.map(\.language)) }
        }
    }
    private let detector = LanguageDetector()
    private var foundLanguages: [String: AVSpeechSynthesisVoice] = [:]
    private let synthesizer = AVSpeechSynthesizer()
    /// Looking a voice up takes time, so each role does it once.
    private var found: [SpeechRole: AVSpeechSynthesisVoice] = [:]
    /// Told apart by identity, so the late callback of a stopped text is not taken for the end of
    /// the one after it.
    private var current: AVSpeechUtterance?

    public init(settings: VoiceSettings, roles: [SpeechRole: VoiceSettings] = [:]) {
        self.settings = settings
        self.roles = roles
        super.init()
        synthesizer.delegate = self
    }

    public func say(_ item: SpeechItem) {
        let settings = roles[item.role] ?? self.settings
        let voice = voice(for: item)
        let utterance = AVSpeechUtterance(string: item.text)
        utterance.voice = voice
        let range = AVSpeechUtteranceMinimumSpeechRate...AVSpeechUtteranceMaximumSpeechRate
        utterance.rate = Float(settings.rate).clamped(to: range)
        utterance.pitchMultiplier = Float((settings.pitch * item.pitch).clamped(to: 0.5...2))
        utterance.volume = Float(settings.volume)
        current = utterance
        synthesizer.speak(utterance)
    }

    func voice(for item: SpeechItem) -> AVSpeechSynthesisVoice? {
        let main = found[item.role] ?? Self.voice(for: roles[item.role] ?? settings)
        found[item.role] = main
        // Prompts and Mint's own words are in no other language.
        guard !languages.isEmpty, [.output, .keys].contains(item.role), let main,
              let language = detector.language(of: item.text, main: main.language, others: languages.map(\.language)),
              let choice = languages.first(where: { $0.language == language }) else { return main }
        var settings = VoiceSettings()
        settings.identifier = choice.voice
        settings.language = language
        let voice = foundLanguages[language] ?? Self.voice(for: settings)
        foundLanguages[language] = voice
        return voice ?? main
    }

    public func stop() {
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    fileprivate func finished(_ id: ObjectIdentifier) {
        guard let current, ObjectIdentifier(current) == id else { return }
        self.current = nil
        onFinish?()
    }

    // MARK: Choosing a voice

    public struct Choice: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var language: String
    }

    /// Installed voices, best quality first within a name.
    public static func voices(language: String?) -> [Choice] {
        AVSpeechSynthesisVoice.speechVoices().filter { language == nil || $0.language == language }.map { voice in
            let quality = switch voice.quality {
            case .premium: " (premium)"
            case .enhanced: " (enhanced)"
            default: ""
            }
            return Choice(id: voice.identifier, name: voice.name + (voice.name.contains("(") ? "" : quality), language: voice.language)
        }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// Languages with a voice: code and name, sorted by name.
    public static func languages() -> [(code: String, name: String)] {
        Set(AVSpeechSynthesisVoice.speechVoices().map(\.language))
            .map { ($0, Locale.current.localizedString(forIdentifier: $0) ?? $0) }
            .sorted { $0.1.localizedCompare($1.1) == .orderedAscending }
    }

    /// Those that lines can be told to be in.
    public static func detectableLanguages() -> [(code: String, name: String)] {
        languages().filter { LanguageDetector.supported.contains(LanguageDetector.code($0.code)) }
    }

    private static func voice(for settings: VoiceSettings) -> AVSpeechSynthesisVoice? {
        // A voice that was removed from macOS falls back to the language's own.
        settings.identifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? AVSpeechSynthesisVoice(language: settings.language)
    }
}

extension SystemVoice: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }
}
