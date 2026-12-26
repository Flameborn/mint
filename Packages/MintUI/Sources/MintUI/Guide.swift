import AppKit
import MintCore
import MintSpeech

/// What someone new to Mint needs to know, in a few pages. The keys are those bound now.
struct GuidePage: Equatable {
    let title: String
    let paragraphs: [String]

    @MainActor static func all(_ commands: MintCommands) -> [GuidePage] {
        func chords(_ id: CommandID, _ layer: KeyLayer, keypad: Bool) -> [KeyChord] {
            commands.chords(for: id, layer: layer).filter { if case .numpad = $0.key { keypad } else { !keypad } }
        }
        func text(_ chords: [KeyChord]) -> String { chords.first?.description ?? "(no key)" }
        func key(_ id: CommandID) -> String { text(chords(id, .always, keypad: false)) }
        func pad(_ id: CommandID) -> String { text(chords(id, .always, keypad: true)) }
        func review(_ id: CommandID) -> String { text(chords(id, .review, keypad: false)) }
        return [
            GuidePage(title: "Who Speaks", paragraphs: [
                "Welcome to Mint. These four pages show how to use it by ear. Return goes to the next page, Escape closes the guide.",
                "Mint reads what programs print, what you type, and the command line as you move in it.",
                "It has a voice of its own. While VoiceOver runs, you choose which of the two reads the terminal, below or with \(key("speech.switchVoice")). Windows like this one are read by VoiceOver.",
                "Control stops speaking. \(key("speech.faster")) and \(key("speech.slower")) change how fast Mint's voice is.",
            ]),
            GuidePage(title: "Reading the Screen", paragraphs: [
                "To read again what was printed, move the review cursor. It leaves the command line alone.",
                "With a numeric keypad: \(pad("review.previousLine")), \(pad("review.line")) and \(pad("review.nextLine")) read the previous, current and next line. \(pad("review.previousWord")), \(pad("review.word")) and \(pad("review.nextWord")) do the same for words, \(pad("review.previousCharacter")), \(pad("review.character")) and \(pad("review.nextCharacter")) for characters.",
                "Without one: \(key("review.toggle")) turns the review layer on. The arrows then read lines and characters, and nothing you press goes to the shell. \(review("review.toggle")) turns it off.",
                "\(key("review.previousCommand")) and \(key("review.nextCommand")) go from command to command. \(key("speech.output")) reads all that the last one printed, \(key("speech.status")) says its exit status.",
            ]),
            GuidePage(title: "The Action Key", paragraphs: [
                "The action key opens or goes to what the review cursor is on: a folder or file that ls printed, an address, the place of an error.",
                "It is \(key("review.act")), \(pad("review.act")) on the keypad, or \(review("review.act")) in the review layer.",
                "\(key("review.actions")) lists everything that can be done there.",
            ]),
            GuidePage(title: "Finding Everything Else", paragraphs: [
                "\(key("commands.show")) lists everything Mint can do, with its keys. Type a few letters to find a command, and Return runs it.",
                "Settings, Keys changes any key. Settings, Reading says how much is read.",
                "This guide stays in the Help menu.",
            ]),
        ]
    }
}

/// The guide, shown at the first launch and from the Help menu. VoiceOver reads each page because its
/// text gets the focus; without VoiceOver Mint's voice does.
@MainActor
public final class GuideWindowController: NSWindowController, NSWindowDelegate {
    private let settings: SettingsStore
    private let speaker: Speaker
    private let commands: MintCommands
    private var pages: [GuidePage] = []
    private(set) var index = 0
    private let content = NSStackView()
    private let back = NSButton(title: "Back", target: nil, action: nil)
    private let next = NSButton(title: "Next", target: nil, action: nil)
    private let voice = NSPopUpButton()
    private let voiceRow = NSStackView()

    public init(settings: SettingsStore, commands: MintCommands, speaker: Speaker) {
        self.settings = settings
        self.commands = commands
        self.speaker = speaker
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.setAccessibilityIdentifier("guide")
        window.delegate = self

        voice.addItems(withTitles: ["Mint's voice", "VoiceOver"])
        voice.target = self
        voice.action = #selector(chooseVoice)
        let question = "While VoiceOver runs, the terminal is read by"
        voice.setAccessibilityLabel(question)
        let label = NSTextField(labelWithString: question)
        label.setAccessibilityElement(false)
        voiceRow.setViews([label, voice], in: .leading)

        for (button, action) in [(back, #selector(goBack)), (next, #selector(goOn))] {
            button.target = self
            button.action = action
        }
        next.keyEquivalent = "\r"
        let buttons = NSStackView(views: [back, next])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 16
        content.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        content.setViews([voiceRow, buttons], in: .bottom)
        window.contentView = content
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// From the first page, with the keys as they are now.
    public func start() {
        pages = GuidePage.all(commands)
        window?.makeKeyAndOrderFront(nil)
        show(0)
    }

    func show(_ page: Int) {
        if pages.isEmpty { pages = GuidePage.all(commands) }
        index = page
        let page = pages[index], text = GuideText(page) { [weak self] in self?.goOn() } onClose: { [weak self] in self?.close() }
        // A new view each time: VoiceOver reads what gets the focus, not what changes under it.
        content.setViews([text], in: .top)
        text.widthAnchor.constraint(equalToConstant: 520).isActive = true
        voice.selectItem(at: settings.value.speechOutput == .mint ? 0 : 1)
        voiceRow.isHidden = index != 0
        back.isEnabled = index > 0
        next.title = index == pages.count - 1 ? "Done" : "Next"
        window?.title = "Getting Started, \(index + 1) of \(pages.count)"
        window?.initialFirstResponder = text
        window?.makeFirstResponder(text)
        window?.recalculateKeyViewLoop()
        if !NSWorkspace.shared.isVoiceOverEnabled || speaker.recorder != nil {
            speaker.say("\(index + 1) of \(pages.count), \(page.title)\n" + page.paragraphs.joined(separator: "\n"))
        }
    }

    @objc func goOn() { if index + 1 < pages.count { show(index + 1) } else { close() } }

    @objc func goBack() { if index > 0 { show(index - 1) } }

    @objc private func chooseVoice() { settings.value.speechOutput = voice.indexOfSelectedItem == 0 ? .mint : .voiceOver }

    public func windowDidResignKey(_ notification: Notification) { speaker.stop() }
}

/// A page's text. It can be explored with VoiceOver and the arrow keys, but Return, Escape and Tab
/// are the window's.
private final class GuideText: NSTextView {
    private var onReturn: () -> Void = {}
    private var onClose: () -> Void = {}

    convenience init(_ page: GuidePage, onReturn: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.init(frame: NSRect(x: 0, y: 0, width: 520, height: 100))
        self.onReturn = onReturn
        self.onClose = onClose
        isEditable = false
        drawsBackground = false
        let spacing = NSMutableParagraphStyle()
        spacing.paragraphSpacing = 10
        let size = NSFont.systemFontSize + 1
        let text = NSMutableAttributedString(string: page.title + "\n", attributes: [.font: NSFont.boldSystemFont(ofSize: size + 5)])
        text.append(NSAttributedString(string: page.paragraphs.joined(separator: "\n"), attributes: [.font: NSFont.systemFont(ofSize: size)]))
        text.addAttributes([.foregroundColor: NSColor.labelColor, .paragraphStyle: spacing], range: NSRange(location: 0, length: text.length))
        textStorage?.setAttributedString(text)
        setSelectedRange(NSRange(location: 0, length: 0))
        setAccessibilityLabel(page.title)
        // As high as its text: nothing is to be scrolled.
        let bounds = text.boundingRect(with: NSSize(width: 520 - 2 * (textContainer?.lineFragmentPadding ?? 5), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
        heightAnchor.constraint(equalToConstant: ceil(bounds.height) + 12).isActive = true
    }

    override func keyDown(with event: NSEvent) {
        switch KeyChord(event: event) {
        case KeyChord(.enter), KeyChord(.numpad("enter")): onReturn()
        case KeyChord(.escape): onClose()
        case KeyChord(.tab): window?.selectNextKeyView(nil)
        case KeyChord(.tab, .shift): window?.selectPreviousKeyView(nil)
        default: super.keyDown(with: event)
        }
    }
}
