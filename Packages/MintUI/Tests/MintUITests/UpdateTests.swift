import Foundation
import MintCore
import MintSpeech
@testable import MintUI
import MintUpdates
import Testing

@MainActor
struct UpdateTests {
    private let defaults: UserDefaults
    private let suite = "mint-update-\(UUID().uuidString)"
    private let settings: SettingsStore
    private let speaker: Speaker
    private let updates: UpdateCoordinator

    @MainActor final class Record { var said: [String] = [], asked = 0, told: [String] = [], installed = 0 }
    private let record = Record()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = SettingsStore(defaults: defaults)
        speaker = Speaker(settings: settings.value)
        updates = UpdateCoordinator(settings: settings, speaker: speaker, current: "0.1.0")
        let record = record
        speaker.recorder = { text, _ in record.said.append(text) }
        updates.tell = { title, _, _ in record.told.append(title) }
        updates.offer = { _, _ in record.asked += 1; return .later }
        updates.install = { _ in record.installed += 1 }
        release("0.2.0")
    }

    private func release(_ version: String) {
        let update = AvailableUpdate(version: AppVersion(version)!, title: "", notes: "", page: nil, dmg: URL(string: "https://example.com/a.dmg")!,
                                     dmgName: "a.dmg", dmgSize: 1, sha256: nil)
        updates.source = { update }
    }

    private func clean() { defaults.removePersistentDomain(forName: suite) }

    @Test func aNewVersionIsSaidOnceAndNeverAsksByItself() async {
        defer { clean() }
        await updates.checkAutomatically()
        await updates.checkAutomatically()
        #expect(record.said == ["Mint 0.2.0 is available. It can be installed from the Mint menu"])
        #expect(record.asked == 0 && record.told.isEmpty)
        #expect(updates.menuTitle == "Update to Mint 0.2.0...")
    }

    @Test func skippedVersionsStayQuietUntilAskedFor() async {
        defer { clean() }
        updates.offer = { _, _ in .skip }
        await updates.check()
        #expect(settings.value.skippedUpdate == "0.2.0")
        record.said = []
        await updates.checkAutomatically()
        #expect(record.said.isEmpty && updates.menuTitle == "Check for Updates...")
        updates.offer = { _, _ in .install }
        await updates.check()
        #expect(record.installed == 1)
        release("0.3.0")
        await updates.checkAutomatically()
        #expect(record.said.last?.hasPrefix("Mint 0.3.0") == true)
    }

    @Test func errorsAndNoNewsAreToldOnlyWhenAsked() async {
        defer { clean() }
        release("0.1.0")
        await updates.checkAutomatically()
        await updates.check()
        updates.source = { throw UpdateError.server(500) }
        await updates.checkAutomatically()
        await updates.check()
        #expect(record.told == ["Mint is up to date", "Mint could not check for updates"])
        #expect(record.said == ["Checking for updates", "Checking for updates"])
    }

    @Test func automaticChecksCanBeTurnedOff() async {
        defer { clean() }
        settings.value.checksForUpdates = false
        await updates.checkAutomatically()
        #expect(record.said.isEmpty)
    }
}
