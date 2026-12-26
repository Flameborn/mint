import Foundation

/// A kind of tab with a name: where and how it starts, and what in it differs from the general settings.
public struct Profile: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    public var name = ""
    // How it starts
    /// Empty is the home folder; may begin with "~".
    public var folder = ""
    /// Typed at the first prompt; empty for none.
    public var command = ""
    /// Empty: as everywhere.
    public var shell = ""
    // What differs; nil is as everywhere.
    public var themeLight: String?
    public var themeDark: String?
    public var fontSize: Double?
    /// The identifier of a voice.
    public var voice: String?
    public var rate: Double?
    public var pitch: Double?
    public var volume: Double?
    public var speaksOutput: Bool?
    public var symbols: SymbolLevel?
    public var keyEcho: KeyEcho?

    public init() {}

    /// Missing fields keep their defaults: one new field must not cost the user all profiles.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T { (try? c.decode(T.self, forKey: key)) ?? standard }
        id = read(.id, UUID())
        name = read(.name, "")
        folder = read(.folder, "")
        command = read(.command, "")
        shell = read(.shell, "")
        themeLight = read(.themeLight, nil)
        themeDark = read(.themeDark, nil)
        fontSize = read(.fontSize, Double?.none)?.clamped(to: 6...96)
        voice = read(.voice, nil)
        rate = read(.rate, Double?.none)?.clamped(to: 0...1)
        volume = read(.volume, Double?.none)?.clamped(to: 0...1)
        pitch = read(.pitch, Double?.none)?.clamped(to: 0.5...2)
        speaksOutput = read(.speaksOutput, nil)
        symbols = read(.symbols, nil)
        keyEcho = read(.keyEcho, nil)
    }

    public var title: String { name.isEmpty ? "New profile" : name }

    /// Where it starts and what runs there. Without its folder nothing runs: a command meant for one
    /// folder must not run in another.
    public func start(home: String, isFolder: (String) -> Bool) -> (folder: String, command: String?, problem: String?) {
        var path = folder.trimmingCharacters(in: .whitespaces)
        if path == "~" || path.hasPrefix("~/") { path = home + path.dropFirst() }
        let command = command.trimmingCharacters(in: .whitespaces)
        if path.isEmpty { return (home, command.isEmpty ? nil : command, nil) }
        guard path.hasPrefix("/"), isFolder(path) else {
            return (home, nil, "The folder \(folder) was not found" + (command.isEmpty ? "" : ", so the command was not run"))
        }
        return (path, command.isEmpty ? nil : command, nil)
    }
}

extension MintSettings {
    public func profile(_ id: UUID?) -> Profile? { id.flatMap { id in profiles.first { $0.id == id } } }

    /// As they are in a tab of the profile.
    public func applying(_ profile: Profile?) -> MintSettings {
        guard let profile else { return self }
        var s = self
        if !profile.shell.isEmpty { s.shell = profile.shell }
        s.themeLight = profile.themeLight ?? themeLight
        s.themeDark = profile.themeDark ?? themeDark
        s.fontSize = profile.fontSize ?? fontSize
        s.voice.identifier = profile.voice ?? voice.identifier
        s.voice.rate = profile.rate ?? voice.rate
        s.voice.volume = profile.volume ?? voice.volume
        s.voice.pitch = profile.pitch ?? voice.pitch
        s.speaksOutput = profile.speaksOutput ?? speaksOutput
        s.symbols = profile.symbols ?? symbols
        s.keyEcho = profile.keyEcho ?? keyEcho
        return s
    }
}
