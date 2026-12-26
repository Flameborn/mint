import Foundation
@testable import MintCore
import Testing

@MainActor
struct CommandRegistryTests {
    private func registry() -> CommandRegistry<Void> {
        let registry = CommandRegistry<Void>()
        registry.register(.init("line.next", "Next Line", keys: [KeyChord(.numpad("9"))], review: [KeyChord(.character("o"))]) { _ in })
        registry.register(.init("line.previous", "Previous Line", keys: [KeyChord(.numpad("7"))], review: [KeyChord(.character("u"))]) { _ in })
        return registry
    }

    @Test func plainLettersWorkOnlyInTheReviewLayer() {
        let r = registry()
        #expect(r.command(for: KeyChord(.character("o")), reviewing: false) == nil)
        #expect(r.command(for: KeyChord(.character("o")), reviewing: true)?.id == "line.next")
        #expect(r.command(for: KeyChord(.numpad("9")), reviewing: false)?.id == "line.next")
        #expect(r.command(for: KeyChord(.numpad("9")), reviewing: true)?.id == "line.next")
    }

    @Test func assigningTakesTheKeyAndResetGivesItBack() {
        let r = registry()
        let key = KeyChord(.numpad("9"))
        r.assign(key, layer: .always, to: "line.previous")
        #expect(r.command(for: key, reviewing: false)?.id == "line.previous")
        #expect(r.chords(for: "line.next", layer: .always).isEmpty)
        #expect(r.hasChangedKeys("line.next"))
        let saved = r.keyOverrides
        r.resetKeys(of: "line.next")
        #expect(r.command(for: key, reviewing: false)?.id == "line.next")
        r.keyOverrides = saved
        #expect(r.command(for: key, reviewing: false)?.id == "line.previous")
    }

    @Test func removedDefaultKeyStaysRemoved() {
        let r = registry()
        r.removeKey(KeyChord(.character("o")), layer: .review, from: "line.next")
        #expect(r.command(for: KeyChord(.character("o")), reviewing: true) == nil)
        #expect(r.keyOverrides.count == 1)
    }

    @Test func chordsReadAndWriteAsWords() {
        for chord in [KeyChord(.numpad("clear")), KeyChord(.numpad("+"), .shift), KeyChord(.character("r"), [.command, .shift]), KeyChord(.pageUp)] {
            #expect(KeyChord(parsing: chord.description) == chord, "\(chord)")
        }
    }
}

@MainActor
struct SettingsTests {
    @Test func missingAndBrokenFieldsKeepDefaults() throws {
        let json = #"{"keyEcho":"words","fontSize":1000,"cursorDelay":"soon","voice":{"rate":7}}"#
        let s = try JSONDecoder().decode(MintSettings.self, from: Data(json.utf8))
        #expect(s.keyEcho == .words)
        #expect(s.fontSize == 96)
        #expect(s.cursorDelay == MintSettings().cursorDelay)
        #expect(s.voice.rate == 1)
    }

    @Test func roundTrip() throws {
        var s = MintSettings()
        s.voice.identifier = "x"
        s.keyBindings = [.init(layer: .review, chord: KeyChord(.up), command: nil)]
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(s)) == s)
    }
}

struct SettingsUpdateTests {
    @Test func triggersOfOlderVersionsAreKept() throws {
        // As 0.1.0 wrote them before triggers could mark lines.
        let old = #"{"triggers":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"n","isEnabled":true,"pattern":"p","isRegex":true,"ignoresCase":false,"program":"","color":"","sound":"Glass","speaks":"","silences":false,"notifies":false,"types":""}],"voice":{"rate":0.7}}"#
        let settings = try JSONDecoder().decode(MintSettings.self, from: Data(old.utf8))
        #expect(settings.triggers.count == 1 && settings.triggers[0].pattern == "p" && settings.triggers[0].isRegex && settings.triggers[0].sound == "Glass")
        #expect(settings.voice.rate == 0.7 && settings.voices.isEmpty)
    }

    @Test func newSettingsSurviveSaving() throws {
        var settings = MintSettings()
        settings.voices["keys"] = VoiceSettings()
        settings.voices["keys"]?.pitch = 1.5
        settings.pronunciations = [Pronunciation("kubectl", "cube control")]
        settings.colorPitch = .problems
        #expect(try JSONDecoder().decode(MintSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }
}

struct HostsAndThemesTests {
    @Test func hostsOfTheConfiguration() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("mint-ssh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".ssh/more"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try "Host inner\n  User root\n".write(to: home.appendingPathComponent(".ssh/more/a.conf"), atomically: true, encoding: .utf8)
        try """
        # Comment
        Include more/*.conf
        Host web www *.example !bad
          HostName 10.0.0.1
          User = admin
          Port 2222
        Host -oProxyCommand=evil
        Host plain
        Match host web
          User nobody
        Host *
          User everyone
        """.write(to: home.appendingPathComponent(".ssh/config"), atomically: true, encoding: .utf8)
        #expect(SSHHosts.user(home: home).map(\.title) == ["inner, as root", "web, admin at 10.0.0.1, port 2222", "www, admin at 10.0.0.1, port 2222", "plain"])
        #expect(SSHHosts.user(home: home.appendingPathComponent("none")).isEmpty)
    }

    @Test func loginsAreToldFromCommands() {
        for login in ["ssh web", "ssh -p 22 me@web", "ssh -v -i key web", "ssh -i '/my keys/a' web", "ssh -i /my\\ keys/a web"] { #expect(SSHHosts.isLogin(login), "\(login)") }
        for other in ["ssh", "ssh web ls", "ssh -p 22 web make test", "ssh -V", "sshd web", "echo a"] { #expect(!SSHHosts.isLogin(other), "\(other)") }
    }

    @Test func serversNeverBecomeOptions() {
        #expect(SSHHosts.arguments("me@web") == ["ssh", "me@web"])
        #expect(SSHHosts.arguments(" me@web:22 ") == ["ssh", "-p", "22", "me@web"])
        #expect(SSHHosts.arguments("fe80::1") == ["ssh", "fe80::1"])
        for bad in ["-oProxyCommand=x", "", "a b", "a\nb", "web:x", ":22", "web:99999"] { #expect(SSHHosts.arguments(bad) == nil, "\(bad)") }
    }

    /// As Basil saves them, with things Mint must leave alone.
    @Test func serversOfBasil() {
        let home = URL(fileURLWithPath: "/Users/me")
        func target(_ rest: String, _ service: String = "sftp") -> String { #"{"service":"\#(service)","authentication":{"automatic":{}},\#(rest)}"# }
        let settings = Data("""
        {"theme": "dark", "connections": [
          {"id": "1", "name": "Shop", "target": \(target(#""host":"shop.example","user":"admin","port":2222,"path":"/srv""#))},
          {"id": "2", "name": "", "target": {"service":"sftp","host":"10.0.0.1","authentication":{"keyFile":{"_0":"~/.ssh/my key"}}}},
          {"id": "3", "name": "Drive", "target": \(target(#""host":"drive""#, "gdrive"))},
          {"id": "4", "name": "Bad", "target": \(target(#""host":"web","user":"-oProxyCommand=x""#))},
          {"id": "5", "name": "Bad", "target": \(target(#""host":"-oProxyCommand=x","user":"me""#))},
          {"id": "6", "name": "New kind", "target": 5},
          {"id": "7", "name": "Same as in the configuration", "target": \(target(#""host":"web""#))}
        ]}
        """.utf8)
        let servers = BasilServers.read(settings, home: home)
        #expect(servers.map(\.title) == ["Shop, admin at shop.example, port 2222, from Basil", "10.0.0.1, from Basil", "Same as in the configuration, web, from Basil"])
        #expect(servers.prefix(2).map(\.arguments) == [["ssh", "-p", "2222", "admin@shop.example"], ["ssh", "-i", "/Users/me/.ssh/my key", "10.0.0.1"]])
        #expect(BasilServers.merged([SSHHost(name: "web")], servers).map(\.name) == ["web", "Shop", "10.0.0.1"])
        #expect(BasilServers.read(Data("no".utf8), home: home).isEmpty)
    }

    @Test func themes() throws {
        func part(_ r: Double, _ g: Double, _ b: Double) -> [String: Any] { ["Red Component": r, "Green Component": g, "Blue Component": b] }
        var file: [String: Any] = ["Foreground Color": part(1, 1, 1), "Background Color": part(0, 0, 0.2)]
        for i in 0..<16 { file["Ansi \(i) Color"] = part(1, 0, 2) }
        let data = try PropertyListSerialization.data(fromPropertyList: file, format: .xml, options: 0)
        let theme = try #require(TerminalTheme(iTerm: data, name: "Mine"))
        #expect(theme.text == 0xFFFFFF && theme.background == 0x000033 && theme.palette == Array(repeating: 0xFF00FF, count: 16) && theme.cursor == nil)
        #expect(TerminalTheme(iTerm: Data("no".utf8), name: "x") == nil)
        var settings = MintSettings()
        settings.customThemes = [theme]
        settings.themeDark = theme.id
        settings.themeLight = "removed"
        #expect(settings.theme(dark: true) == theme && settings.theme(dark: false) == .standardLight)
        #expect(TerminalTheme.builtIn.allSatisfy { $0.palette.isEmpty || $0.palette.count == 16 })
    }
}
