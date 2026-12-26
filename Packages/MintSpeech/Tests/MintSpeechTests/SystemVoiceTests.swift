import AVFoundation
import MintCore
@testable import MintSpeech
import Testing

/// The macOS voice itself, at volume 0: the queue only goes on when it reports the end of a text.
@MainActor
@Suite(.enabled(if: !AVSpeechSynthesisVoice.speechVoices().isEmpty))
struct SystemVoiceTests {
    @Test func reportsTheEndButNotOfStoppedTexts() async throws {
        var settings = VoiceSettings()
        settings.volume = 0
        settings.rate = 1
        let voice = SystemVoice(settings: settings)
        var ends = 0
        voice.onFinish = { ends += 1 }
        voice.say(SpeechItem("A long text that is stopped before anyone could have read it to its end"))
        try await Task.sleep(for: .milliseconds(100))
        voice.stop()
        voice.say(SpeechItem("ok"))
        for _ in 0..<500 where ends == 0 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(ends == 1)
        #expect(!SystemVoice.languages().isEmpty)
    }

    private func silent() -> VoiceSettings {
        var settings = VoiceSettings()
        settings.volume = 0
        settings.rate = 1
        return settings
    }

    @Test func aStoppedTextIsNotTakenForTheNext() async throws {
        let voice = SystemVoice(settings: silent())
        var ends = 0
        voice.onFinish = { ends += 1 }
        for _ in 0..<300 {
            voice.say(SpeechItem("A line that is never read to its end, because the next one follows at once"))
            await Task.yield()
            voice.stop()
        }
        voice.say(SpeechItem("A line that is read to its end, and that takes longer than the callbacks of the others"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(ends == 0)
        for _ in 0..<500 where ends == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ends == 1)
    }

    @Test func keysThatPiledUpDoNotSilenceIt() async throws {
        let voice = SystemVoice(settings: silent())
        var ends = 0
        voice.onFinish = { ends += 1 }
        for _ in 0..<60 {
            voice.stop()
            voice.say(SpeechItem("README.md"))
        }
        let start = ContinuousClock.now
        for _ in 0..<500 where ends == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(ends == 1)
        // The synthesizer would have been silent for more than 5 seconds.
        #expect(start.duration(to: .now) < .seconds(5))
    }

    @Test func goesOnWithANewSynthesizer() async throws {
        let voice = SystemVoice(settings: silent())
        var ends = 0
        voice.onFinish = { ends += 1 }
        voice.say(SpeechItem("A long text that the old synthesizer does not read to its end"))
        voice.sayAgain(SpeechItem("ok"))
        for _ in 0..<500 where ends == 0 { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(ends == 1)
    }

    @Test func noVoiceGetsWhatItCouldTakeForATag() {
        #expect(SystemVoice.withoutTags("one <foo> two") == "one  foo> two")
        #expect(SystemVoice.withoutTags("<speak>one") == " speak>one")
        #expect(SystemVoice.withoutTags("a < b") == "a  less  b")
        #expect(SystemVoice.withoutTags("<") == " less ")
        #expect(SystemVoice.withoutTags("a & b > c &lt;") == "a & b > c &lt;")
    }
}
