import Foundation
@testable import MintCore
import Testing

struct KeyReplacementTests {
    @Test func textWithEscapes() {
        #expect(KeyReplacement.bytes(#"\eb\r\n\t\\\x01a\u{E9}"#.replacingOccurrences(of: #"\u{E9}"#, with: "\u{E9}")) == Data([0x1b, 0x62, 0x0d, 0x0a, 0x09, 0x5c, 1, 0x61, 0xc3, 0xa9]))
        // What is no escape stays as it is.
        #expect(KeyReplacement.bytes(#"\q\x4\x+1\"#) == Data(#"\q\x4\x+1\"#.utf8))
    }

    @Test func theProgramsOwnGoesFirst() throws {
        var s = MintSettings(), all = KeyReplacement(), vim = KeyReplacement(), off = KeyReplacement(), empty = KeyReplacement()
        let key = KeyChord(.left, .option)
        (all.key, all.keys) = (key, [KeyChord(.home)])
        (vim.key, vim.program, vim.sendsText, vim.text) = (key, "vim", true, "b")
        (off.key, off.keys, off.isEnabled) = (KeyChord(.up), [KeyChord(.down)], false)
        empty.key = KeyChord(.down)
        s.keyReplacements = [all, vim, off, empty]
        #expect(s.keyReplacement(for: key, in: "zsh") == all && s.keyReplacement(for: key, in: "Vim") == vim)
        #expect(s.keyReplacement(for: KeyChord(.up), in: "zsh") == nil && s.keyReplacement(for: KeyChord(.down), in: "zsh") == nil && s.keyReplacement(for: KeyChord(.left), in: "zsh") == nil)
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(s)).keyReplacements == s.keyReplacements)
    }
}
