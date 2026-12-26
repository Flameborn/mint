import AppKit
import MintCore
import MintSpeech
@testable import MintUI
import Testing

@MainActor
struct GuideTests {
    private func commands() -> MintCommands {
        let commands = MintCommands()
        BuiltinCommands.register(in: commands)
        return commands
    }

    @Test func theGuideNamesTheKeysAsTheyAre() {
        let commands = commands()
        var text = GuidePage.all(commands).flatMap(\.paragraphs).joined(separator: "\n")
        #expect(!text.contains("(no key)"))
        for key in ["Option+Cmd+V", "Numpad 7, Numpad 8 and Numpad 9", "Cmd+R turns the review layer on", "Esc turns it off", "It is Cmd+Return, Numpad Enter on the keypad, or Return in", "Shift+Cmd+P lists"] {
            #expect(text.contains(key), "\(key)")
        }
        commands.removeKey(KeyChord(.character("p"), [.command, .shift]), layer: .always, from: "commands.show")
        commands.assign(KeyChord(.function(1), .command), layer: .always, to: "commands.show")
        text = GuidePage.all(commands).flatMap(\.paragraphs).joined(separator: "\n")
        #expect(text.contains("Cmd+F1 lists"))
    }

    @Test func returnGoesThroughThePagesAndTheTextHasTheFocus() throws {
        let suite = "mint-guide-\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults), speaker = Speaker(settings: settings.value)
        var said: [String] = []
        speaker.recorder = { text, _ in said.append(text) }
        let guide = GuideWindowController(settings: settings, commands: commands(), speaker: speaker), window = try #require(guide.window)
        guide.show(0)
        for page in 0..<4 {
            #expect(guide.index == page && window.title == "Getting Started, \(page + 1) of 4")
            #expect(said.count == page + 1 && said.last?.hasPrefix("\(page + 1) of 4, ") == true)
            let text = try #require(window.firstResponder as? NSTextView)
            #expect(said.last?.contains(text.accessibilityLabel() ?? "none") == true)
            window.layoutIfNeeded()
            // All of the text is in the window.
            let manager = try #require(text.layoutManager), container = try #require(text.textContainer)
            manager.ensureLayout(for: container)
            #expect(manager.usedRect(for: container).height <= text.frame.height)
            #expect(try #require(window.contentView).bounds.contains(text.frame), "\(text.frame) in \(window.frame)")
            guard page < 3 else { break }
            text.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                             characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        }
        guide.goBack()
        #expect(guide.index == 2)
    }
}
