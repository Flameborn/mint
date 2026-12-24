import MintReader
import Testing

struct ExitStatusReadingTests {
    @Test func saidOnlyWhenThePromptDoesNot() {
        var fish = ExitStatusReading()
        #expect(fish.message(status: nil, prompt: "me@mac ~> ") == nil)
        #expect(fish.message(status: 1, prompt: "me@mac ~ [1]> ") == nil)
        // Again: the prompt before it had the number as well.
        #expect(fish.message(status: 1, prompt: "me@mac ~ [1]> ") == nil)
        #expect(fish.message(status: 130, prompt: "me@mac ~ [SIGINT]> ") == nil)
        #expect(fish.message(status: 0, prompt: "me@mac ~> ") == nil)
        #expect(fish.message(status: 2, prompt: "me@mac ~> ") == "Exit status 2")
    }

    @Test func otherNumbersInThePromptDoNotCount() {
        var zsh = ExitStatusReading()
        #expect(zsh.message(status: 0, prompt: "~/part 1 12:01 %") == nil)
        #expect(zsh.message(status: 1, prompt: "~/part 1 12:02 %") == "Exit status 1")
        #expect(zsh.message(status: 1, prompt: "1 ~/part 1 12:02 %") == nil)
    }
}
