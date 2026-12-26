import Foundation
@testable import MintCore
import Testing

struct ProfileTests {
    @Test func changesOnlyWhatItNames() {
        var s = MintSettings(), p = Profile()
        #expect(s.applying(p) == s && s.applying(nil) == s)
        s.voice.rate = 0.7
        p.voice = "v"
        p.pitch = 1.5
        p.fontSize = 20
        p.speaksOutput = false
        let own = s.applying(p)
        #expect(own.voice.identifier == "v" && own.voice.pitch == 1.5 && own.voice.rate == 0.7 && own.voice.volume == s.voice.volume && own.fontSize == 20 && !own.speaksOutput)
        #expect(own.symbols == s.symbols && own.themeDark == s.themeDark)
    }

    @Test func punctuationComesBackAsItWas() throws {
        var s = MintSettings()
        s.symbols = .all
        s.saysPunctuation = false
        s = try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(s))
        #expect(!s.saysPunctuation)
        s.saysPunctuation = true
        #expect(s.symbols == .all && s.saysSymbols)
        s.symbols = .none
        #expect(!s.saysPunctuation)
        s.saysPunctuation = true
        #expect(s.symbols == .some)
    }

    @Test func survivesSavingAndMissingFields() throws {
        var s = MintSettings(), p = Profile()
        p.name = "Web"
        p.symbols = .all
        s.profiles = [p]
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(s)).profiles == [p])
        let old = try JSONDecoder().decode(MintSettings.self, from: Data(#"{"profiles":[{"name":"A","fontSize":900}]}"#.utf8))
        #expect(old.profiles.first?.name == "A" && old.profiles.first?.fontSize == 96 && old.profile(old.profiles[0].id) != nil)
    }

    @Test func runsNothingWithoutItsFolder() {
        var p = Profile()
        p.command = " make "
        #expect(p.start(home: "/h") { _ in false } == ("/h", "make", nil))
        p.folder = "~/x"
        #expect(p.start(home: "/h") { $0 == "/h/x" } == ("/h/x", "make", nil))
        #expect(p.start(home: "/h") { _ in false } == ("/h", nil, "The folder ~/x was not found, so the command was not run"))
        p.folder = "relative"
        #expect(p.start(home: "/h") { _ in true }.command == nil)
    }
}
