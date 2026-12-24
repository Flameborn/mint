import AppKit
import MintCore
import MintReader

/// Every command Mint has. Menus, keys and the key settings are all made from this list.
///
/// The numeric keypad reviews all the time, laid out like in desktop screen readers: lines on
/// 7 8 9, words on 4 5 6, characters on 1 2 3. Keyboards without one use the review layer, which
/// is switched on with a key: arrows, Page Up, Page Down, Home and End then review, and a few letters
/// ask for things (S for the exit status). Every other key still goes to the shell.
@MainActor
public enum BuiltinCommands {
    public static let menus = ["Shell", "Edit", "Review", "Speech"]

    public static func register(in registry: MintCommands) {
        func add(_ id: CommandID, _ title: String, _ menu: String, _ keys: [KeyChord] = [], review: [KeyChord] = [],
                 _ run: @escaping @MainActor (TerminalWindowController) -> Void) {
            registry.register(.init(id, title, menu: menu, keys: keys, review: review, run: run))
        }
        func pad(_ key: String, _ modifiers: KeyChord.Modifiers = []) -> KeyChord { KeyChord(.numpad(key), modifiers) }
        func key(_ character: String, _ modifiers: KeyChord.Modifiers = []) -> KeyChord { KeyChord(.character(character), modifiers) }

        // Shell
        add("window.new", "New Window", "Shell", [key("n", .command)]) { $0.openWindow?($0.session.localFolder, nil) }
        add("window.newTab", "New Tab", "Shell", [key("t", .command)]) { $0.openWindow?($0.session.localFolder, $0.window) }
        add("window.close", "Close", "Shell", [key("w", .command)]) { $0.window?.performClose(nil) }

        // Edit
        add("edit.copy", "Copy Selection", "Edit", [key("c", .command)], review: [key("c")]) {
            guard let text = $0.session.review.finishSelection(), !text.isEmpty else { return $0.session.speaker.say("Nothing selected") }
            $0.copy(text, "Copied \(text.count) character\(text.count == 1 ? "" : "s")")
        }
        add("edit.copyOutput", "Copy Command Output", "Edit", [key("c", [.command, .shift])]) {
            let lines = $0.session.review.outputOfCommand()
            guard !lines.isEmpty else { return $0.session.speaker.say("No output") }
            $0.copy(lines.joined(separator: "\n"), "Copied \(lines.count) line\(lines.count == 1 ? "" : "s") of output")
        }
        add("edit.paste", "Paste", "Edit", [key("v", .command)]) { $0.paste() }
        add("edit.select", "Start or Cancel Selection", "Edit", [pad("enter", .shift)], review: [key("r")]) {
            if $0.session.review.isSelecting {
                _ = $0.session.review.finishSelection()
                $0.answer("Selection cancelled")
            } else {
                $0.session.review.startSelection()
                $0.answer("Selecting from \($0.session.review.character())")
            }
        }

        // Review
        add("review.toggle", "Review Layer", "Review", [pad("clear"), key("r", .command)], review: [KeyChord(.escape)]) {
            $0.isReviewing.toggle()
            if $0.isReviewing {
                $0.answer("Review on, \($0.session.review.line())")
            } else {
                $0.session.review.reset()
                $0.answer("Review off")
            }
        }
        add("review.previousLine", "Previous Line", "Review", [pad("7")], review: [KeyChord(.up)]) { $0.answer($0.session.review.moveLine(-1)) }
        add("review.line", "Current Line", "Review", [pad("8")]) { $0.answer($0.session.review.line()) }
        add("review.nextLine", "Next Line", "Review", [pad("9")], review: [KeyChord(.down)]) { $0.answer($0.session.review.moveLine(1)) }
        add("review.previousWord", "Previous Word", "Review", [pad("4")], review: [KeyChord(.left, .option)]) { $0.answer($0.session.review.moveWord(-1)) }
        add("review.word", "Current Word, Twice Spells", "Review", [pad("5")]) { $0.answer($0.session.review.word(spelled: $0.isRepeated)) }
        add("review.nextWord", "Next Word", "Review", [pad("6")], review: [KeyChord(.right, .option)]) { $0.answer($0.session.review.moveWord(1)) }
        add("review.previousCharacter", "Previous Character", "Review", [pad("1")], review: [KeyChord(.left)]) { $0.answer($0.session.review.moveCharacter(-1)) }
        add("review.character", "Current Character, Twice Phonetic", "Review", [pad("2")]) { $0.answer($0.session.review.character(phonetic: $0.isRepeated)) }
        add("review.nextCharacter", "Next Character", "Review", [pad("3")], review: [KeyChord(.right)]) { $0.answer($0.session.review.moveCharacter(1)) }
        add("review.lineStart", "Start of Line", "Review", [pad("1", .shift)], review: [KeyChord(.home)]) { $0.answer($0.session.review.moveToLineStart()) }
        add("review.lineEnd", "End of Line", "Review", [pad("3", .shift)], review: [KeyChord(.end)]) { $0.answer($0.session.review.moveToLineEnd()) }
        add("review.pageUp", "Page Up", "Review", [pad("-"), KeyChord(.pageUp, .shift)], review: [KeyChord(.pageUp)]) { $0.answer($0.session.review.movePage(-1)) }
        add("review.pageDown", "Page Down", "Review", [pad("+"), KeyChord(.pageDown, .shift)], review: [KeyChord(.pageDown)]) { $0.answer($0.session.review.movePage(1)) }
        add("review.top", "Top of Scrollback", "Review", [pad("7", .shift), KeyChord(.home, .shift)], review: [KeyChord(.pageUp, .control), KeyChord(.home, .command)]) { $0.answer($0.session.review.moveToTop()) }
        add("review.bottom", "Bottom", "Review", [pad("9", .shift), KeyChord(.end, .shift)], review: [KeyChord(.pageDown, .control), KeyChord(.end, .command)]) { $0.answer($0.session.review.moveToBottom()) }
        add("review.screenTop", "Top of Screen", "Review", [pad("-", .shift)], review: [KeyChord(.home, .control)]) {
            $0.terminal.showReviewCursor()
            $0.answer($0.session.review.moveInScreen(toEnd: false))
        }
        add("review.screenBottom", "Bottom of Screen", "Review", [pad("+", .shift)], review: [KeyChord(.end, .control)]) {
            $0.terminal.showReviewCursor()
            $0.answer($0.session.review.moveInScreen(toEnd: true))
        }
        add("review.previousCommand", "Previous Command", "Review", [pad("/"), KeyChord(.up, .command)], review: [key("p")]) { $0.answer($0.session.review.moveCommand(-1)) }
        add("review.nextCommand", "Next Command", "Review", [pad("*"), KeyChord(.down, .command)], review: [key("n")]) { $0.answer($0.session.review.moveCommand(1)) }
        add("review.toCursor", "Back to the Cursor", "Review", [pad("enter")], review: [KeyChord(.enter)]) {
            $0.session.review.reset()
            $0.answer($0.session.review.line())
        }
        add("review.style", "Colours and Style", "Review", [pad("0")], review: [key("a")]) { $0.session.speaker.say($0.session.review.style()) }
        add("review.place", "Position", "Review", [pad(".")], review: [key("w")]) { $0.session.speaker.say($0.session.review.place()) }

        // Speech
        add("speech.stop", "Stop Speaking", "Speech", [key(".", .command)], review: [KeyChord(.space)]) { $0.session.speaker.stop() }
        add("speech.readOn", "Read On from Here", "Speech", [pad("=")], review: [key("f")]) { $0.session.speaker.say(lines: $0.session.review.linesToEnd(), interrupting: true) }
        add("speech.output", "Read Command Output", "Speech", [key("o", [.command, .shift])], review: [key("t")]) {
            let text = SpokenText($0.settingsValue)
            let lines = $0.session.review.outputOfCommand().map(text.line).filter { !$0.isEmpty }
            $0.session.speaker.say(lines: lines.isEmpty ? ["No output"] : lines, interrupting: true)
        }
        add("speech.status", "Exit Status", "Speech", [key("e", .command)], review: [key("s")]) { $0.session.speaker.say($0.session.statusText) }
        add("speech.suggestion", "Suggestion", "Speech", [key("g", .command)], review: [key("g")]) { $0.session.speaker.say($0.session.suggestionText) }
        add("speech.repeat", "Repeat Last", "Speech", [key("l", .command)]) { $0.session.speaker.say($0.session.speaker.last) }
        add("speech.quiet", "Read New Output", "Speech", [key("q", [.command, .option])], review: [key("q")]) {
            $0.session.isQuiet.toggle()
            $0.session.speaker.say($0.session.isQuiet ? "New output is not read" : "New output is read")
        }
        add("speech.faster", "Faster", "Speech", [KeyChord(.up, [.command, .option])]) { changeRate($0, 0.02) }
        add("speech.slower", "Slower", "Speech", [KeyChord(.down, [.command, .option])]) { changeRate($0, -0.02) }
        add("speech.switchVoice", "Switch Between Mint's Voice and VoiceOver", "Speech", [key("v", [.command, .option])]) {
            $0.settingsValue.speechOutput = $0.settingsValue.speechOutput == .mint ? .voiceOver : .mint
            let toVoiceOver = $0.settingsValue.speechOutput == .voiceOver
            $0.session.speaker.say(!toVoiceOver ? "Mint's voice" : $0.session.speaker.usesVoiceOver ? "VoiceOver" : "VoiceOver, when it runs")
        }
    }

    private static func changeRate(_ controller: TerminalWindowController, _ delta: Double) {
        let rate = (controller.settingsValue.voice.rate + delta).clamped(to: 0...1)
        controller.settingsValue.voice.rate = rate
        controller.session.speaker.say("Rate \(Int((rate * 100).rounded()))")
    }
}
