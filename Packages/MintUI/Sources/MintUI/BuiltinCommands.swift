import AppKit
import MintCore
import MintReader

/// Every command Mint has. Menus, keys and the key settings are all made from this list.
///
/// The numeric keypad reviews all the time, laid out like in desktop screen readers: lines on
/// 7 8 9, words on 4 5 6, characters on 1 2 3. Keyboards without one use the review layer, which
/// is switched on with a key: arrows, Page Up, Page Down, Home and End then review, and a few letters
/// ask for things (S for the exit status). No other key does anything.
@MainActor
public enum BuiltinCommands {
    /// The menu named after the app, which has other items too.
    public static let appMenu = "Mint"
    /// Stands last.
    public static let helpMenu = "Help"
    /// What works without a terminal in front too; the app does it.
    public static let appCommands: Set<CommandID> = ["window.new", "window.newTab", "window.quick", "app.checkForUpdates", "app.guide"]
    public static let menus = ["Shell", "Tabs", "Panes", "Edit", "Review", "Screen", "Speech", "Watch", SentCommands.menu, ProfileCommands.menu, PluginCenter.menu]
    /// Their commands come and go while Mint runs.
    static let changingMenus = [SentCommands.menu, ProfileCommands.menu, PluginCenter.menu]
    static func isAppCommand(_ id: CommandID) -> Bool { appCommands.contains(id) || ProfileCommands.profile(id) != nil }

    public static func register(in registry: MintCommands) {
        func add(_ id: CommandID, _ title: String, _ menu: String, _ keys: [KeyChord] = [], review: [KeyChord] = [],
                 _ run: @escaping @MainActor (TerminalWindowController) -> Void) {
            registry.register(.init(id, title, menu: menu, keys: keys, review: review, run: run))
        }
        func pad(_ key: String, _ modifiers: KeyChord.Modifiers = []) -> KeyChord { KeyChord(.numpad(key), modifiers) }
        func key(_ character: String, _ modifiers: KeyChord.Modifiers = []) -> KeyChord { KeyChord(.character(character), modifiers) }

        add("app.checkForUpdates", "Check for Updates...", appMenu) { $0.runInApp?("app.checkForUpdates") }

        add("app.guide", "Getting Started", helpMenu) { $0.runInApp?("app.guide") }

        // Shell
        add("window.new", "New Window", "Shell", [key("n", .command)]) { $0.openWindow?($0.session.localFolder, nil, nil) }
        add("window.newTab", "New Tab", "Shell", [key("t", .command)]) { $0.newTab() }
        registry.register(.init("window.quick", "Quick Terminal", menu: "Shell", everywhere: [key("t", [.control, .shift])]) { $0.runInApp?("window.quick") })
        add("profiles.show", "Open Profile...", ProfileCommands.menu, [key("p", [.command, .option])]) { $0.showProfiles() }
        add("tmux.start", "Start or Attach tmux Here", "Shell", [key("t", [.command, .option])]) { $0.startTmux() }
        add("tmux.sessions", "tmux Sessions...", "Shell", [key("s", [.command, .option])]) { $0.showTmuxSessions() }
        add("tmux.detach", "Detach from tmux", "Shell", [key("t", [.command, .option, .shift])]) { $0.detachFromTmux() }
        add("servers.show", "Connect to Server...", "Shell", [key("k", .command)]) { $0.showServers() }
        add("commands.show", "All Commands...", "Shell", [key("p", [.command, .shift])]) { $0.showPalette() }
        add("history.show", "Commands of This Pane...", "Shell", [key("h", [.command, .shift])], review: [key("h")]) { $0.showHistory() }
        add("folder.basil", "Show Folder in Basil", "Shell", [key("b", .command)], review: [key("b")]) { $0.showFolderInBasil() }
        add("window.close", "Close Pane or Tab", "Shell", [key("w", .command)]) { $0.closePane() }
        add("window.closeAll", "Close Tab with All Panes", "Shell", [key("w", [.command, .shift])]) { $0.window?.performClose(nil) }

        // Tabs. macOS has keys for the next and the previous one.
        for number in 1...8 { add(CommandID(rawValue: "tab.\(number)"), "Tab \(number)", "Tabs", [key("\(number)", .command)]) { $0.goToTab(number) } }
        add("tab.last", "Last Tab", "Tabs", [key("9", .command)]) { $0.goToTab(nil) }
        add("tab.moveLeft", "Move Tab Left", "Tabs", [KeyChord(.left, [.command, .shift])]) { $0.moveTab(by: -1) }
        add("tab.moveRight", "Move Tab Right", "Tabs", [KeyChord(.right, [.command, .shift])]) { $0.moveTab(by: 1) }

        // Panes
        add("pane.splitRight", "Split to the Right", "Panes", [key("d", .command)]) { $0.split(isRow: true) }
        add("pane.splitDown", "Split Below", "Panes", [key("d", [.command, .shift])]) { $0.split(isRow: false) }
        add("pane.left", "Pane on the Left", "Panes", [KeyChord(.left, [.command, .control])]) { $0.goToPane(.left) }
        add("pane.right", "Pane on the Right", "Panes", [KeyChord(.right, [.command, .control])]) { $0.goToPane(.right) }
        add("pane.up", "Pane Above", "Panes", [KeyChord(.up, [.command, .control])]) { $0.goToPane(.up) }
        add("pane.down", "Pane Below", "Panes", [KeyChord(.down, [.command, .control])]) { $0.goToPane(.down) }
        add("pane.next", "Next Pane", "Panes", [KeyChord(.function(6), .command)]) { $0.goToPane(by: 1) }
        add("pane.previous", "Previous Pane", "Panes", [KeyChord(.function(6), [.command, .shift])]) { $0.goToPane(by: -1) }
        add("pane.list", "Panes...", "Panes", [key("p", [.command, .control])]) { $0.showPanes() }
        add("pane.only", "Show Only This Pane", "Panes", [KeyChord(.enter, [.command, .control])]) { $0.toggleOnlyPane() }
        add("pane.edgeLeft", "Move Edge Left", "Panes", [KeyChord(.left, [.command, .control, .shift])]) { $0.movePaneEdge(isRow: true, -0.05) }
        add("pane.edgeRight", "Move Edge Right", "Panes", [KeyChord(.right, [.command, .control, .shift])]) { $0.movePaneEdge(isRow: true, 0.05) }
        add("pane.edgeUp", "Move Edge Up", "Panes", [KeyChord(.up, [.command, .control, .shift])]) { $0.movePaneEdge(isRow: false, -0.05) }
        add("pane.edgeDown", "Move Edge Down", "Panes", [KeyChord(.down, [.command, .control, .shift])]) { $0.movePaneEdge(isRow: false, 0.05) }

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
        add("edit.select", "Start or Cancel Selection", "Edit", [pad("5", .shift)], review: [key("r")]) {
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
                if $0.settingsValue.tracksCursor { $0.session.review.reset() }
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
        add("review.toCursor", "Back to the Cursor", "Review", [pad("0", .shift)], review: [KeyChord(.backspace)]) {
            $0.session.review.reset()
            $0.answer($0.session.review.line())
        }
        add("review.track", "Review Cursor Follows the Cursor", "Review", [key("r", [.command, .option])], review: [key("o")]) {
            $0.settingsValue.tracksCursor.toggle()
            let isOn = $0.settingsValue.tracksCursor
            if isOn { $0.session.review.reset() }
            $0.answer(isOn ? "Cursor tracking on, \($0.session.review.line())" : "Cursor tracking off")
        }
        add("review.style", "Colours and Style", "Review", [pad("0")], review: [key("a")]) { $0.session.speaker.say($0.session.review.style()) }
        add("review.place", "Position", "Review", [pad(".")], review: [key("w")]) { $0.session.speaker.say($0.session.review.place()) }

        add("review.image", "Recognise Image", "Review", [key("i", [.command, .option])], review: [key("i")]) { $0.session.recognizeImage() }

        add("review.search", "Search...", "Review", [key("f", .command)]) { $0.search() }
        add("review.searchUp", "Earlier Match", "Review", [KeyChord(.left, [.command, .option])], review: [key(",")]) { $0.searchNext(-1) }
        add("review.searchDown", "Later Match", "Review", [KeyChord(.right, [.command, .option])], review: [key(".")]) { $0.searchNext(1) }
        add("review.previousProblem", "Previous Error or Warning", "Review", [KeyChord(.up, [.command, .shift])], review: [key("e")]) { $0.answer($0.session.review.moveProblem(-1)) }
        add("review.nextProblem", "Next Error or Warning", "Review", [KeyChord(.down, [.command, .shift])], review: [key("e", .shift)]) { $0.answer($0.session.review.moveProblem(1)) }
        add("review.previousMark", "Previous Marked Line", "Review", [], review: [key("m")]) { $0.answer($0.session.review.moveMark(-1)) }
        add("review.nextMark", "Next Marked Line", "Review", [], review: [key("m", .shift)]) { $0.answer($0.session.review.moveMark(1)) }
        add("review.cellLeft", "Previous Table Cell", "Review", [], review: [KeyChord(.left, .shift)]) { $0.answer($0.session.review.moveCell(across: -1, down: 0)) }
        add("review.cellRight", "Next Table Cell", "Review", [], review: [KeyChord(.right, .shift)]) { $0.answer($0.session.review.moveCell(across: 1, down: 0)) }
        add("review.cellUp", "Table Cell Above", "Review", [], review: [KeyChord(.up, .shift)]) { $0.answer($0.session.review.moveCell(across: 0, down: -1)) }
        add("review.cellDown", "Table Cell Below", "Review", [], review: [KeyChord(.down, .shift)]) { $0.answer($0.session.review.moveCell(across: 0, down: 1)) }
        add("links.show", "Links...", "Review", [key("l", [.command, .shift])], review: [key("l")]) { $0.showLinks() }
        add("review.act", "Open or Go There", "Review", [pad("enter"), KeyChord(.enter, .command)], review: [KeyChord(.enter)]) { $0.act() }
        add("review.actions", "Actions...", "Review", [pad("enter", .shift), KeyChord(.enter, [.command, .shift])], review: [KeyChord(.enter, .shift)]) { $0.showActions() }

        // Screen
        add("region.read", "Read This Part of the Screen", "Screen", [key("r", [.command, .shift])], review: [key("v")]) { $0.session.speaker.say(lines: $0.session.readRegion(), interrupting: true) }
        add("region.follow", "Follow Only This Part", "Screen", [], review: [key("v", .shift)]) { $0.session.speaker.say($0.session.followRegion()) }
        add("region.silence", "Silence This Part", "Screen", [], review: [key("x")]) { $0.session.speaker.say($0.session.silenceRegion()) }
        for n in 1...9 {
            add(CommandID(rawValue: "place.read\(n)"), "Read Place \(n), Twice Follows It", "Screen", [key("\(n)", [.command, .option])], review: [key("\(n)")]) {
                $0.session.speaker.say($0.session.readPlace(n, toggleFollowing: $0.isRepeated))
            }
            add(CommandID(rawValue: "place.mark\(n)"), "Mark Line as Place \(n)", "Screen", [], review: [key("\(n)", .shift)]) { $0.session.speaker.say($0.session.markPlace(n)) }
        }

        // Watch
        add("watch.end", "Tell Me When the Command Ends", "Watch", [key("e", [.command, .shift])]) { $0.session.speaker.say($0.session.watchEnd()) }
        add("watch.quiet", "Tell Me When It Is Quiet", "Watch", [key("i", [.command, .shift])]) { $0.session.speaker.say($0.session.watchQuiet()) }
        add("watch.text", "Tell Me When It Prints...", "Watch", [key("f", [.command, .shift])]) { $0.watchText() }

        // Speech
        add("speech.summary", "Summary of Command Output", "Speech", [key("y", [.command, .shift])], review: [key("y")]) { $0.session.speaker.say($0.session.review.outputSummary()) }
        add("speech.stop", "Stop Speaking", "Speech", [key(".", .command)], review: [KeyChord(.space)]) { $0.session.speaker.stop() }
        add("speech.readOn", "Read On from Here", "Speech", [pad("=")], review: [key("f")]) { $0.session.speaker.say(lines: $0.session.review.linesToEnd(), interrupting: true) }
        add("speech.output", "Read Command Output", "Speech", [key("o", [.command, .shift])], review: [key("t")]) {
            let text = $0.session.spokenText
            let lines = $0.session.review.outputOfCommand().map(text.line).filter { !$0.isEmpty }
            $0.session.speaker.say(lines: lines.isEmpty ? ["No output"] : lines, interrupting: true)
        }
        add("speech.status", "Exit Status", "Speech", [key("e", .command)], review: [key("s")]) { $0.session.speaker.say($0.session.statusText) }
        add("speech.suggestion", "Suggestion", "Speech", [key("g", .command)], review: [key("g")]) { $0.session.speaker.say($0.session.suggestionText) }
        add("speech.repeat", "Repeat Last", "Speech", [key("l", .command)]) { $0.session.speaker.say($0.session.speaker.last) }
        add("speech.quiet", "Read New Output", "Speech", [key("s", .command)], review: [key("q")]) {
            $0.session.isQuiet.toggle()
            $0.session.speaker.say($0.session.isQuiet ? "Speech off" : "Speech on")
        }
        add("speech.punctuation", "Say Punctuation and Symbols", "Speech", [key("u", [.command, .option])], review: [key("u")]) {
            $0.settingsValue.saysPunctuation.toggle()
            $0.session.speaker.say($0.settingsValue.saysPunctuation ? "Punctuation on" : "Punctuation off")
        }
        add("speech.code", "Code Reading: All Symbols and Indentation", "Speech", [key("c", [.command, .option])], review: [key("d")]) { $0.session.speaker.say($0.session.toggleCodeReading()) }
        add("speech.faster", "Faster", "Speech", [KeyChord(.up, [.command, .option])]) { changeRate($0, 0.02) }
        add("speech.slower", "Slower", "Speech", [KeyChord(.down, [.command, .option])]) { changeRate($0, -0.02) }
        add("speech.switchVoice", "Switch Between Mint's Voice and VoiceOver", "Speech", [key("v", [.command, .option])]) {
            $0.settingsValue.speechOutput = $0.settingsValue.speechOutput == .mint ? .voiceOver : .mint
            let toVoiceOver = $0.settingsValue.speechOutput == .voiceOver
            $0.session.speaker.say(!toVoiceOver ? "Mint's voice" : $0.session.speaker.usesVoiceOver ? "VoiceOver" : "VoiceOver, when it runs")
        }
    }

    private static func changeRate(_ controller: TerminalWindowController, _ delta: Double) {
        // The rate that is heard here: the profile's, if it has its own.
        let index = controller.settingsValue.profiles.firstIndex { $0.id == controller.profile && $0.rate != nil }
        let old = index.flatMap { controller.settingsValue.profiles[$0].rate } ?? controller.settingsValue.voice.rate, rate = (old + delta).clamped(to: 0...1)
        if let index { controller.settingsValue.profiles[index].rate = rate } else { controller.settingsValue.voice.rate = rate }
        controller.session.speaker.say("Rate \(Int((rate * 100).rounded()))")
    }
}
