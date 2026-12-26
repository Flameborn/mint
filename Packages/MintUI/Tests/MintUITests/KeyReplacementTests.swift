import Foundation
import MintCore
import MintTerminal
@testable import MintUI
import Testing

@MainActor @Suite(.serialized)
struct KeyReplacementSessionTests {
    @Test func programsGetOtherKeysAndText() async throws {
        var s = MintSettings()
        func rule(_ key: KeyChord, keys: [KeyChord] = [], text: String = "", program: String = "") {
            var rule = KeyReplacement()
            (rule.key, rule.keys, rule.text, rule.sendsText, rule.program) = (key, keys, text, !text.isEmpty, program)
            s.keyReplacements.append(rule)
        }
        let f = (1...7).map { KeyChord(.function($0)) }
        rule(f[0], keys: [KeyChord(.escape), KeyChord(.character("b"))])
        rule(f[1], keys: [KeyChord(.character("a"), .control)])
        rule(f[2], keys: [KeyChord(.character("f"), .option), KeyChord(.character("q"), .shift)])
        rule(f[3], text: #"\x02text \e[Z"#)
        rule(f[4], keys: [KeyChord(.up)], program: "cat")
        rule(f[5], keys: [KeyChord(.up)], program: "vim")
        rule(f[6], text: #"\r"#)
        try await LiveSession.run(s) { live in
            #expect(live.session.run("stty -echoctl; cat -v") == nil)
            try await live.wait("cat") { live.session.foregroundProgram == "cat" }
            try await live.wait("its rules") { live.session.sendReplacement(for: f[4]) }
            for key in f[0...3] { #expect(live.session.sendReplacement(for: key)) }
            #expect(!live.session.sendReplacement(for: f[5]) && !live.session.sendReplacement(for: KeyChord(.left)))
            #expect(live.session.sendReplacement(for: f[6]))
            try await live.wait("what cat got") { live.said.contains { $0.contains("text") } }
            let lines = live.session.engine.snapshot().rows.map(\.trimmedText)
            #expect(lines.contains("^[[A^[b^A^[fQ^Btext ^[[Z"), "\(lines)")
        }
    }

    /// Asking for the layout again and again once ended Mint.
    @Test func theLayoutCanBeAskedForOften() {
        for _ in 0..<200 {
            #expect(GlobalKeys.keyCode(.character("b")) != nil)
            #expect(GlobalKeys.shiftedText(0) != nil)
        }
    }

    @Test func titles() {
        var rule = KeyReplacement()
        #expect(KeyReplacementSettings.title(rule) == "New replacement")
        rule.key = KeyChord(.left, .option)
        #expect(KeyReplacementSettings.title(rule) == "Option+Left sends itself")
        (rule.keys, rule.program, rule.isEnabled) = ([KeyChord(.escape), KeyChord(.character("b"))], "vim", false)
        #expect(KeyReplacementSettings.title(rule) == "Option+Left sends Esc, B, in vim, off")
    }
}
