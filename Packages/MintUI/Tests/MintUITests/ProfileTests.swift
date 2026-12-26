import AppKit
import MintCore
@testable import MintUI
import Testing

@MainActor
struct ProfileTests {
    @Test func aWindowHasItsProfile() async throws {
        var s = MintSettings(), p = Profile()
        p.name = "Web"
        p.speaksOutput = false
        s.profiles = [p]
        let live = try LiveSession(s, profile: p.id)
        defer { live.close() }
        live.window.runAtStart(command: "echo hello; touch done")
        try await live.wait("the command") { FileManager.default.fileExists(atPath: live.home.appendingPathComponent("done").path) }
        try await live.wait("its end") { live.session.lastCommand != nil }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!live.said.contains("hello"))
        #expect(live.window.window?.title.hasPrefix("Web") == true && live.window.tabName.hasPrefix("Web"))
        // Panes belong to the same profile.
        live.window.split(isRow: true)
        live.session.isActive = true
        live.session.type("echo pane; false")
        try await live.wait("the end in the pane") { live.session.lastCommand?.status == 1 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!live.said.contains("pane"))
        // Changed while it is open.
        live.window.settingsValue.profiles[0].speaksOutput = nil
        live.window.applySettings()
        live.session.type("echo again")
        try await live.wait("the output") { live.said.contains("again") }
    }

    @Test func commandsFollowTheProfiles() {
        let commands = MintCommands(), profiles = ProfileCommands(commands: commands)
        BuiltinCommands.register(in: commands)
        var a = Profile(), b = Profile()
        a.name = "A"
        b.name = "B"
        profiles.update([a, b])
        #expect(commands.allCommands.filter { $0.menu == ProfileCommands.menu }.map(\.title) == ["Open Profile...", "Open A", "Open B"])
        let key = KeyChord(parsing: "Cmd+T")!, before = commands.command(for: key, reviewing: false)?.id
        commands.assign(key, layer: .always, to: ProfileCommands.id(a))
        a.name = "C"
        profiles.update([b, a])
        #expect(commands.command(for: key, reviewing: false)?.title == "Open C" && ProfileCommands.profile(ProfileCommands.id(a)) == a.id)
        profiles.update([b])
        #expect(commands.command(for: key, reviewing: false)?.id == before && commands.keyOverrides.isEmpty)
    }
}
