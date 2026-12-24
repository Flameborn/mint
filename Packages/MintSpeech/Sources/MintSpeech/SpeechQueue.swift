import Foundation
import MintCore

/// One text to say, and how.
public struct SpeechItem: Sendable, Equatable {
    public var text: String
    public var role: SpeechRole
    /// Times the pitch of the voice.
    public var pitch: Double

    public init(_ text: String, _ role: SpeechRole = .output, pitch: Double = 1) {
        self.text = text
        self.role = role
        self.pitch = pitch
    }
}

/// A voice that says one text at a time.
@MainActor
public protocol Voice: AnyObject {
    /// Called when a text was said to its end, not when it was stopped.
    var onFinish: (() -> Void)? { get set }
    func say(_ item: SpeechItem)
    func stop()
}

/// What Mint says, in order. Answers to keys cut off everything; output waits its turn, and when
/// a program prints much faster than anyone can listen, the oldest waiting lines are dropped and
/// counted instead of being read minutes later.
@MainActor
public final class SpeechQueue {
    private let voice: any Voice
    private var waiting: [SpeechItem] = []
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

    public func say(_ item: SpeechItem, interrupting: Bool) {
        if interrupting { stop() }
        guard !item.text.isEmpty else { return }
        waiting.append(item)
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
            voice.say(SpeechItem("\(count) lines skipped", .message))
        } else {
            voice.say(waiting.removeFirst())
        }
    }
}
