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
