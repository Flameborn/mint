import Foundation
import MintCore
import Observation

/// The plugins that Mint comes with and those in its Plugins folder (Application Support/Mint/Plugins),
/// one folder per plugin with a plugin.json: which are on, what they may do, their logs. All are off until
/// the user turns them on.
@MainActor
@Observable
public final class PluginManager {
    public struct Entry: Identifiable, Equatable {
        /// The manifest's id, or the folder's name when plugin.json could not be read.
        public var id: String
        public var folder: URL
        public var manifest: PluginManifest?
        /// Why it does not run, if it should.
        public var problem: String?
        /// Comes with Mint.
        public var isBundled = false
        public var isEnabled = false
        public var isLoaded = false
        public var granted: Set<PluginPermission> = []
        /// What it printed, and its errors, newest last.
        public var log: [String] = []

        public var name: String { manifest?.name ?? folder.lastPathComponent }
    }

    public private(set) var entries: [Entry] = []
    public let folder: URL
    @ObservationIgnored public weak var host: (any PluginHost)?
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var loaded: [String: Plugin] = [:]
    @ObservationIgnored private let dataFolder: URL

    /// Plugins inside the app.
    @ObservationIgnored private let bundled: URL?

    /// `support` is Application Support/Mint.
    public init(support: URL, bundled: URL?, settings: SettingsStore) {
        self.bundled = bundled
        folder = support.appendingPathComponent("Plugins", isDirectory: true)
        dataFolder = support.appendingPathComponent("Plugin Data", isDirectory: true)
        self.settings = settings
    }

    /// Reads plugin.json of every folder again.
    public func scan() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func folders(in folder: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        let own = folders(in: folder), all = own + (bundled.map(folders) ?? [])
        var result: [Entry] = []
        for (index, folder) in all.enumerated() {
            var entry = Entry(id: folder.lastPathComponent, folder: folder)
            entry.isBundled = index >= own.count
            do {
                let manifest = try PluginManifest.read(in: folder)
                entry.manifest = manifest
                // A changed copy in the user's folder takes the place of Mint's.
                if entry.isBundled, result.contains(where: { $0.id == manifest.id }) { continue }
                if result.contains(where: { $0.id == manifest.id }) {
                    entry.id = "folder " + folder.lastPathComponent
                    entry.manifest = nil
                    entry.problem = "Another plugin already has the id \(manifest.id)"
                } else {
                    let setting = settings.value.plugins[manifest.id], old = entries.first { $0.id == manifest.id }
                    entry.id = manifest.id
                    entry.problem = old?.problem
                    entry.log = old?.log ?? []
                    entry.isEnabled = setting?.enabled ?? false
                    entry.granted = Set((setting?.granted ?? []).compactMap(PluginPermission.init))
                    entry.isLoaded = loaded[manifest.id] != nil
                }
            } catch {
                entry.problem = (error as? PluginError)?.message ?? error.localizedDescription
            }
            result.append(entry)
        }
        for id in Array(loaded.keys) where !result.contains(where: { $0.id == id && $0.manifest != nil }) { loaded.removeValue(forKey: id)?.stop() }
        entries = result
    }

    /// Starts the plugins that are on.
    public func startEnabled() async {
        scan()
        for entry in entries where entry.isEnabled && entry.manifest != nil && !entry.isLoaded { await load(entry.id) }
    }

    /// Turning on asks, also for a plugin without permissions: every plugin sees what the terminals show.
    public func setEnabled(_ id: String, _ on: Bool) async {
        guard let entry = entries.first(where: { $0.id == id }), let manifest = entry.manifest else { return }
        guard on else {
            unload(id)
            save(id, PluginSetting(enabled: false, granted: entry.granted.map(\.rawValue).sorted()))
            return change(id) { $0.problem = nil }
        }
        if settings.value.plugins[id] == nil || !manifest.wanted.isSubset(of: entry.granted) {
            guard let host, await host.ask(.permissions(plugin: manifest.name, permissions: manifest.wanted.sorted()), terminal: nil) == .confirmed else { return }
        }
        save(id, PluginSetting(enabled: true, granted: manifest.wanted.map(\.rawValue).sorted()))
        await load(id)
    }

    /// Starts it again with its files as they are now.
    public func reload(_ id: String) async {
        unload(id)
        scan()
        if entries.first(where: { $0.id == id })?.isEnabled == true { await load(id) }
    }

    /// When Mint quits.
    public func stopAll() { for id in Array(loaded.keys) { unload(id) } }

    private func save(_ id: String, _ setting: PluginSetting) {
        settings.value.plugins[id] = setting
        change(id) {
            $0.isEnabled = setting.enabled
            $0.granted = Set(setting.granted.compactMap(PluginPermission.init))
        }
    }

    private func change(_ id: String, _ change: (inout Entry) -> Void) {
        if let index = entries.firstIndex(where: { $0.id == id }) { change(&entries[index]) }
    }

    private func append(_ line: String, to id: String) { change(id) { $0.log = $0.log.suffix(199) + [line] } }

    private func load(_ id: String) async {
        guard loaded[id] == nil, let entry = entries.first(where: { $0.id == id }), let manifest = entry.manifest else { return }
        do {
            // What it asks for since it was turned on is not given.
            let plugin = try Plugin(manifest: manifest, folder: entry.folder, granted: entry.granted.intersection(manifest.wanted), host: host, dataFolder: dataFolder) { [weak self] line in
                Task { @MainActor in self?.append(line, to: id) }
            }
            loaded[id] = plugin
            change(id) { $0.problem = nil; $0.isLoaded = true }
            try await plugin.start()
        } catch {
            // Turned off while it started.
            guard entries.first(where: { $0.id == id })?.isEnabled == true else { return }
            let message = (error as? PluginError)?.message ?? error.localizedDescription
            unload(id)
            append("Error starting: \(message)", to: id)
            change(id) { $0.problem = message }
        }
    }

    private func unload(_ id: String) {
        loaded.removeValue(forKey: id)?.stop()
        change(id) { $0.isLoaded = false }
    }

    // MARK: What sessions ask

    public func listens(to event: String) -> Bool { loaded.values.contains { $0.listens(to: event) } }

    /// The plugins' readers one after the other, in the order of their ids; nil is a line that is not read.
    /// The speech waits for this, so a plugin has a tenth of a second, and one that is too slow three times is stopped.
    public func read(_ lines: [PluginLine]) -> [String?] {
        var texts: [String?] = lines.map(\.text)
        for (id, plugin) in loaded.sorted(by: { $0.key < $1.key }) where plugin.listens(to: "reader") {
            let shown = texts.indices.filter { texts[$0] != nil }
            guard !shown.isEmpty else { break }
            let current = shown.map { index in
                var line = lines[index]
                line.text = texts[index] ?? ""
                return line
            }
            if let answer = plugin.read(current, timeout: 0.1) {
                for (index, text) in zip(shown, answer) { texts[index] = text }
            } else if plugin.isTooSlow {
                unload(id)
                let message = "It was too slow at reading lines, so it was stopped"
                append(message, to: id)
                change(id) { $0.problem = message }
                host?.say("Plugin \(plugin.manifest.name) was stopped: it is too slow", interrupting: false)
            }
        }
        return texts
    }

    /// `runner` is the plugin whose command this is about. It is not told, or it could answer itself forever.
    public func send(_ event: PluginEvent, terminal: Int, runner: String?) {
        for (id, plugin) in loaded where id != runner { plugin.send(event, terminal: terminal) }
    }
}
