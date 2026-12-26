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

    @Test func noVoiceGetsWhatItCouldTakeForATag() {
        #expect(SystemVoice.withoutTags("one <foo> two") == "one  foo> two")
        #expect(SystemVoice.withoutTags("<speak>one") == " speak>one")
        #expect(SystemVoice.withoutTags("a < b") == "a  less  b")
        #expect(SystemVoice.withoutTags("<") == " less ")
        #expect(SystemVoice.withoutTags("a & b > c &lt;") == "a & b > c &lt;")
    }
}
