import Foundation

/// A voice that says one text at a time.
@MainActor
public protocol Voice: AnyObject {
    /// Called when a text was said to its end, not when it was stopped.
    var onFinish: (() -> Void)? { get set }
    func say(_ text: String)
    func stop()
}

/// What Mint says, in order. Answers to keys cut off everything; output waits its turn, and when
/// a program prints much faster than anyone can listen, the oldest waiting lines are dropped and
/// counted instead of being read minutes later.
@MainActor
public final class SpeechQueue {
    private let voice: any Voice
    private var waiting: [String] = []
    private var dropped = 0
    public private(set) var isSpeaking = false
    public var mostWaiting: Int
    public var isEmpty: Bool { waiting.isEmpty && !isSpeaking }

    public init(voice: any Voice, mostWaiting: Int = 500) {
        self.voice = voice
        self.mostWaiting = mostWaiting
        voice.onFinish = { [weak self] in
            self?.isSpeaking = false
            self?.next()
        }
    }

    public func say(_ text: String, interrupting: Bool) {
        if interrupting { stop() }
        guard !text.isEmpty else { return }
        waiting.append(text)
        if waiting.count > mostWaiting {
            dropped += waiting.count - mostWaiting
            waiting.removeFirst(waiting.count - mostWaiting)
        }
        next()
    }

    public func stop() {
        waiting = []
        dropped = 0
        if isSpeaking {
            isSpeaking = false
            voice.stop()
        }
    }

    private func next() {
        guard !isSpeaking, !waiting.isEmpty else { return }
        isSpeaking = true
        if dropped > 0 {
            let count = dropped
            dropped = 0
            voice.say("\(count) lines skipped")
        } else {
            voice.say(waiting.removeFirst())
        }
    }
}
