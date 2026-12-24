import AppKit
import MintCore
@testable import MintUI
import Testing

@MainActor
struct CommandTests {
    @Test func noDefaultKeyIsUsedTwiceAndEveryCommandHasAMenu() {
        let registry = MintCommands()
        BuiltinCommands.register(in: registry)
        for layer in KeyLayer.allCases {
            var seen: [KeyChord: CommandID] = [:]
            for command in registry.allCommands {
                for chord in registry.chords(for: command.id, layer: layer) {
                    #expect(seen[chord] == nil, "\(chord) runs \(command.id.rawValue) and \(seen[chord]?.rawValue ?? "")")
                    seen[chord] = command.id
                }
            }
        }
        for command in registry.allCommands { #expect(command.menu.map(BuiltinCommands.menus.contains) == true) }
    }

    @Test func numpadIsToldApartFromTheDigits() throws {
        func event(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                          characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        #expect(KeyChord(event: try event(0x59, "7", .numericPad)) == KeyChord(.numpad("7")))
        #expect(KeyChord(event: try event(0x1A, "7")) == KeyChord(.character("7")))
        #expect(KeyChord(event: try event(0x4C, "\u{3}", .numericPad)) == KeyChord(.numpad("enter")))
    }

    @Test func durations() {
        #expect(TerminalSession.duration(1.23) == "\(1.2.formatted()) seconds")
        #expect(TerminalSession.duration(61) == "1 minute 1 second")
        #expect(TerminalSession.duration(7260) == "2 hours 1 minute")
    }
}
