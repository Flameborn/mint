import MintSpeech
import Testing

@MainActor
private final class FakeVoice: Voice {
    var onFinish: (() -> Void)?
    var said: [String] = []
    var stops = 0
    func say(_ item: SpeechItem) { said.append(item.text) }
    func stop() { stops += 1 }
}

@MainActor
struct SpeechQueueTests {
    @Test func outputWaitsAndAnswersInterrupt() {
        let voice = FakeVoice(), queue = SpeechQueue(voice: voice)
        queue.say(SpeechItem("one"), interrupting: false)
        queue.say(SpeechItem("two"), interrupting: false)
        #expect(voice.said == ["one"])
        voice.onFinish?()
        #expect(voice.said == ["one", "two"])
        queue.say(SpeechItem("three"), interrupting: false)
        queue.say(SpeechItem("key"), interrupting: true)
        #expect(voice.said == ["one", "two", "key"])
        #expect(voice.stops == 1)
        voice.onFinish?()
        #expect(queue.isEmpty)
    }

    @Test func floodsAreCountedNotKept() {
        let voice = FakeVoice(), queue = SpeechQueue(voice: voice, mostWaiting: 3)
        for i in 0..<10 { queue.say(SpeechItem("\(i)"), interrupting: false) }
        for _ in 0..<4 { voice.onFinish?() }
        #expect(voice.said == ["0", "6 lines skipped", "7", "8", "9"])
    }
}
