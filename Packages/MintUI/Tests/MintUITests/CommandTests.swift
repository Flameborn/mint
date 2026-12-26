import AppKit
import Carbon.HIToolbox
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
        for command in registry.allCommands { #expect(command.menu.map((BuiltinCommands.menus + [BuiltinCommands.appMenu, BuiltinCommands.helpMenu]).contains) == true) }
    }

    @Test func theActionKeyIsReturnAndKeypadEnter() {
        let registry = MintCommands()
        BuiltinCommands.register(in: registry)
        #expect(registry.command(for: KeyChord(.enter), reviewing: true)?.id == "review.act")
        #expect(registry.command(for: KeyChord(.numpad("enter")), reviewing: false)?.id == "review.act")
        #expect(registry.command(for: KeyChord(.enter, .shift), reviewing: true)?.id == "review.actions")
        #expect(registry.command(for: KeyChord(.numpad("enter"), .shift), reviewing: false)?.id == "review.actions")
        #expect(registry.command(for: KeyChord(.backspace), reviewing: true)?.id == "review.toCursor")
        #expect(registry.command(for: KeyChord(.numpad("0"), .shift), reviewing: false)?.id == "review.toCursor")
        #expect(registry.command(for: KeyChord(.numpad("5"), .shift), reviewing: false)?.id == "edit.select")
        // Return without the layer is the shell's.
        #expect(registry.command(for: KeyChord(.enter), reviewing: false) == nil)
    }

    /// A key is found by what it types, wherever the layout has it.
    @Test func globalKeysFollowTheLayout() throws {
        func code(_ character: String, _ layout: String) throws -> UInt32? {
            let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(layout)"] as CFDictionary
            let sources = try #require(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
            return GlobalKeys.keyCode(typing: character, in: try #require(sources.first))
        }
        #expect(try code("t", "US") == UInt32(kVK_ANSI_T))
        #expect(try code("z", "German") == UInt32(kVK_ANSI_Y))
        #expect(try code("5", "US") == UInt32(kVK_ANSI_5))
        #expect(try code("t", "Russian") == nil)
        #expect(GlobalKeys.keyCode(.character("t")) != nil && GlobalKeys.keyCode(.numpad("5")) == UInt32(kVK_ANSI_Keypad5))
        #expect(!GlobalKeys.isAllowed(KeyChord(.character("t"), .shift)) && GlobalKeys.isAllowed(KeyChord(.function(5))))
        #expect(GlobalKeys.modifiers([.control, .shift]) == UInt32(controlKey | shiftKey))
    }

    @Test func theQuickTerminalHasAGlobalKeyThatCanBeChanged() {
        let registry = MintCommands()
        BuiltinCommands.register(in: registry)
        #expect(registry.chords(for: "window.quick", layer: .everywhere) == [KeyChord(.character("t"), [.control, .shift])])
        let model = KeysModel(registry: registry)
        model.selection = "edit.copy"
        model.layer = .everywhere
        #expect(model.commands.map(\.id) == ["window.quick"] && model.selection == nil)
        model.selection = "window.quick"
        model.record(KeyChord(.character("t")))
        #expect(model.recorded == nil)
        // One that nothing on the Mac uses, for a moment.
        let rare = KeyChord(.function(19), [.control, .option, .shift, .command])
        model.remove(KeyChord(.character("t"), [.control, .shift]))
        model.record(rare)
        model.assignRecorded()
        let keys = GlobalKeys(commands: registry) { _ in }
        #expect(keys.update().isEmpty)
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
