import Foundation
import MintCore
import Testing

@MainActor
struct CommandRegistryTests {
    private func registry() -> CommandRegistry<Void> {
        let registry = CommandRegistry<Void>()
        registry.register(.init("line.next", "Next Line", keys: [KeyChord(.numpad("9"))], review: [KeyChord(.character("o"))]) { _ in })
        registry.register(.init("line.previous", "Previous Line", keys: [KeyChord(.numpad("7"))], review: [KeyChord(.character("u"))]) { _ in })
        return registry
    }

    @Test func plainLettersWorkOnlyInTheReviewLayer() {
        let r = registry()
        #expect(r.command(for: KeyChord(.character("o")), reviewing: false) == nil)
        #expect(r.command(for: KeyChord(.character("o")), reviewing: true)?.id == "line.next")
        #expect(r.command(for: KeyChord(.numpad("9")), reviewing: false)?.id == "line.next")
        #expect(r.command(for: KeyChord(.numpad("9")), reviewing: true)?.id == "line.next")
    }

    @Test func assigningTakesTheKeyAndResetGivesItBack() {
        let r = registry()
        let key = KeyChord(.numpad("9"))
        r.assign(key, layer: .always, to: "line.previous")
        #expect(r.command(for: key, reviewing: false)?.id == "line.previous")
        #expect(r.chords(for: "line.next", layer: .always).isEmpty)
        #expect(r.hasChangedKeys("line.next"))
        let saved = r.keyOverrides
        r.resetKeys(of: "line.next")
        #expect(r.command(for: key, reviewing: false)?.id == "line.next")
        r.keyOverrides = saved
        #expect(r.command(for: key, reviewing: false)?.id == "line.previous")
    }

    @Test func removedDefaultKeyStaysRemoved() {
        let r = registry()
        r.removeKey(KeyChord(.character("o")), layer: .review, from: "line.next")
        #expect(r.command(for: KeyChord(.character("o")), reviewing: true) == nil)
        #expect(r.keyOverrides.count == 1)
    }

    @Test func chordsReadAndWriteAsWords() {
        for chord in [KeyChord(.numpad("clear")), KeyChord(.numpad("+"), .shift), KeyChord(.character("r"), [.command, .shift]), KeyChord(.pageUp)] {
            #expect(KeyChord(parsing: chord.description) == chord, "\(chord)")
        }
    }
}

@MainActor
struct SettingsTests {
    @Test func missingAndBrokenFieldsKeepDefaults() throws {
        let json = #"{"keyEcho":"words","fontSize":1000,"cursorDelay":"soon","voice":{"rate":7}}"#
        let s = try JSONDecoder().decode(MintSettings.self, from: Data(json.utf8))
        #expect(s.keyEcho == .words)
        #expect(s.fontSize == 96)
        #expect(s.cursorDelay == MintSettings().cursorDelay)
        #expect(s.voice.rate == 1)
    }

    @Test func roundTrip() throws {
        var s = MintSettings()
        s.voice.identifier = "x"
        s.keyBindings = [.init(layer: .review, chord: KeyChord(.up), command: nil)]
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(s)) == s)
    }
}

struct SettingsUpdateTests {
    @Test func triggersOfOlderVersionsAreKept() throws {
        // As 0.1.0 wrote them before triggers could mark lines.
        let old = #"{"triggers":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"n","isEnabled":true,"pattern":"p","isRegex":true,"ignoresCase":false,"program":"","color":"","sound":"Glass","speaks":"","silences":false,"notifies":false,"types":""}],"voice":{"rate":0.7}}"#
        let settings = try JSONDecoder().decode(MintSettings.self, from: Data(old.utf8))
        #expect(settings.triggers.count == 1 && settings.triggers[0].pattern == "p" && settings.triggers[0].isRegex && settings.triggers[0].sound == "Glass")
        #expect(settings.voice.rate == 0.7 && settings.voices.isEmpty)
    }

    @Test func newSettingsSurviveSaving() throws {
        var settings = MintSettings()
        settings.voices["keys"] = VoiceSettings()
        settings.voices["keys"]?.pitch = 1.5
        settings.pronunciations = [Pronunciation("kubectl", "cube control")]
        settings.colorPitch = .problems
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}
