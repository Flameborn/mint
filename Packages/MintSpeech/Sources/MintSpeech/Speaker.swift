import AppKit
import MintCore

/// Says everything Mint has to say, through Mint's voice or VoiceOver as the settings ask.
@MainActor
public final class Speaker {
    private let own: SystemVoice
    private let voiceOver = VoiceOverVoice()
    private let ownQueue: SpeechQueue
    private let voiceOverQueue: SpeechQueue
    public var output: SpeechOutput
    /// For tests: gets every text instead of a voice.
    public var recorder: ((String, _ interrupting: Bool) -> Void)?
    public private(set) var last = ""

    public init(settings: MintSettings) {
        own = SystemVoice(settings: settings.voice)
        ownQueue = SpeechQueue(voice: own)
        voiceOverQueue = SpeechQueue(voice: voiceOver)
        output = settings.speechOutput
    }

    public func apply(_ settings: MintSettings) {
        own.settings = settings.voice
        if output != settings.speechOutput { stop() }
        output = settings.speechOutput
    }

    public var usesVoiceOver: Bool { output == .voiceOver && NSWorkspace.shared.isVoiceOverEnabled }
    private var queue: SpeechQueue { usesVoiceOver ? voiceOverQueue : ownQueue }

    /// `interrupting` for the answer to a key; not for what arrives on its own.
    public func say(_ text: String, interrupting: Bool = true) {
        guard !text.isEmpty else { return }
        last = text
        if let recorder { return recorder(text, interrupting) }
        if usesVoiceOver { voiceOver.interruptsNext = interrupting }
        queue.say(text, interrupting: interrupting)
    }

    /// Several lines that belong together. VoiceOver gets them as one announcement, because a
    /// new announcement would cut off the one before.
    public func say(lines: [String], interrupting: Bool) {
        if usesVoiceOver, recorder == nil {
            say(lines.joined(separator: "\n"), interrupting: interrupting)
        } else {
            for (index, line) in lines.enumerated() { say(line, interrupting: interrupting && index == 0) }
        }
    }

    public func stop() {
        ownQueue.stop()
        voiceOverQueue.stop()
    }
}

/// VoiceOver as a voice. macOS does not tell apps when an announcement was read, and a medium
/// announcement cuts off the one before it, so the next one waits for an estimated reading time.
@MainActor
final class VoiceOverVoice: Voice {
    var onFinish: (() -> Void)?
    var interruptsNext = false
    private var timer: Timer?
    /// Slow enough for the default VoiceOver rate; faster readers get short pauses, never cut lines.
    static let charactersPerSecond = 16.0

    func say(_ text: String) {
        if interruptsNext { Announcement.postImmediately(text) } else { Announcement.post(text, interrupting: false) }
        interruptsNext = false
        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: 0.3 + Double(text.count) / Self.charactersPerSecond, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onFinish?() }
        }
    }

    func stop() {
        timer?.invalidate()
        // Nothing to say, but the focus change cuts off the announcement being read.
        Announcement.postImmediately(" ")
    }
}
