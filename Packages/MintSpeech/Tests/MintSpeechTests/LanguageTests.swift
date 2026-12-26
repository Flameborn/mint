import AVFoundation
import MintCore
@testable import MintSpeech
import Testing

@MainActor
struct LanguageTests {
    private let detector = LanguageDetector()
    private func language(_ text: String, _ main: String = "en-US", _ others: [String] = ["de-DE", "fr-FR"]) -> String? { detector.language(of: text, main: main, others: others) }

    @Test func whatProgramsPrintStaysInTheMainLanguage() {
        for line in ["total 48", "drwxr-xr-x  5 user staff 160 Dec 26 10:15 Documents", "error: cannot find 'foo' in scope", "Already up to date.", "import os sys json",
                     "sudo systemctl restart nginx", "zsh: command not found: foo", "usage: git [-v | --version] [-h | --help]", "make: *** No rule to make target all. Stop.",
                     "/Users/x/Dokumente/Die Datei.txt", "Datei", "Die-Datei-ist.nicht/gefunden --wurde=1", "docker compose up", "cargo build --release", "vim main.rs", "node_modules src dist package.json"] {
            #expect(language(line) == nil, "\(line)")
        }
    }

    @Test func linesInAChosenLanguage() {
        #expect(language("Die Datei wurde nicht gefunden.") == "de-DE")
        #expect(language("2026-12-26 10:15 Keine Berechtigung f\u{fc}r diesen Ordner: /tmp/a") == "de-DE")
        #expect(language("Aucun fichier ou dossier de ce type") == "fr-FR")
        #expect(language("ls -la Dokumente Bilder") == "de-DE")
        // Main and chosen change places; English is known although nobody chose it.
        #expect(language("The file could not be opened.", "de-DE", ["en-GB"]) == "en-GB")
        #expect(language("The file could not be opened.", "de-DE", ["fr-FR"]) == nil)
        #expect(language("Die Datei wurde nicht gefunden.", "de-AT", ["de-DE"]) == nil)
        #expect(language("Die Datei wurde nicht gefunden.", "en-US", []) == nil)
    }

    @Test(.enabled(if: Set(["de-DE", "en-US"]).isSubset(of: AVSpeechSynthesisVoice.speechVoices().map(\.language))))
    func onlyLinesGetTheVoice() {
        var settings = VoiceSettings()
        settings.language = "en-US"
        let voice = SystemVoice(settings: settings), text = "Die Datei wurde nicht gefunden."
        #expect(voice.voice(for: SpeechItem(text))?.language == "en-US")
        voice.languages = [LanguageVoice(language: "de-DE")]
        #expect(voice.voice(for: SpeechItem(text))?.language == "de-DE" && voice.voice(for: SpeechItem(text, .keys))?.language == "de-DE")
        #expect(voice.voice(for: SpeechItem(text, .message))?.language == "en-US" && voice.voice(for: SpeechItem("Already up to date."))?.language == "en-US")
        let clock = ContinuousClock(), time = clock.measure { for _ in 0..<100 { _ = voice.voice(for: SpeechItem(text)) } }
        #expect(time < .milliseconds(500), "\(time)")
    }
}
