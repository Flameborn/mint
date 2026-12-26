import Foundation

/// Commands are the single entry point for user actions: menus, keys, the review layer and later
/// scripts all run commands by ID. Keys are bound per layer and can be changed in the settings.
public struct CommandID: RawRepresentable, Hashable, Sendable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public var description: String { rawValue }
}

/// Which keys are looked up: the ones that always work, or the ones that work only while the
/// review layer is on (plain letters and arrows, which otherwise belong to the shell), or the ones that
/// work while another app is in front.
public enum KeyLayer: String, Codable, Sendable, CaseIterable {
    case always, review, everywhere
}

/// One change to the default keys: `chord` runs `command` in `layer`, or nothing when `command`
/// is nil (a default key the user removed).
public struct KeyBindingOverride: Codable, Hashable, Sendable {
    public var layer: KeyLayer
    public var chord: KeyChord
    public var command: CommandID?

    public init(layer: KeyLayer, chord: KeyChord, command: CommandID?) {
        self.layer = layer
        self.chord = chord
        self.command = command
    }
}

@MainActor
public final class CommandRegistry<Context> {
    public struct Command {
        public let id: CommandID
        public let title: String
        /// The menu that lists the command; nil for commands reached only by key.
        public let menu: String?
        public let keys: [KeyLayer: [KeyChord]]
        /// Needs no window in front, so it can have keys in the layer `everywhere`.
        public let worksEverywhere: Bool
        public let run: @MainActor (Context) -> Void

        public init(_ id: CommandID, _ title: String, menu: String? = nil, keys: [KeyChord] = [],
                    review: [KeyChord] = [], everywhere: [KeyChord]? = nil, run: @escaping @MainActor (Context) -> Void) {
            self.id = id
            self.title = title
            self.menu = menu
            self.keys = [.always: keys, .review: review, .everywhere: everywhere ?? []]
            worksEverywhere = everywhere != nil
            self.run = run
        }
    }

    private struct Slot: Hashable {
        var layer: KeyLayer
        var chord: KeyChord
    }

    private var commands: [CommandID: Command] = [:]
    private var order: [CommandID] = []
    private var defaults: [Slot: CommandID] = [:]
    private var overrides: [Slot: CommandID?] = [:]

    /// Called after every change to the user's keys (to save them).
    public var onKeysChange: (() -> Void)?

    public init() {}

    public func register(_ command: Command) {
        if commands[command.id] == nil { order.append(command.id) }
        commands[command.id] = command
        for (layer, chords) in command.keys {
            for chord in chords { defaults[Slot(layer: layer, chord: chord)] = command.id }
        }
    }

    /// Takes a command away (a plugin was turned off). Keys the user gave it stay for its return.
    public func unregister(_ id: CommandID) {
        commands[id] = nil
        order.removeAll { $0 == id }
        defaults = defaults.filter { $0.value != id }
    }

    public func command(_ id: CommandID) -> Command? { commands[id] }
    public var allCommands: [Command] { order.compactMap { commands[$0] } }

    /// The command of a key: the review layer's first while it is on, then the ones that always work.
    public func command(for chord: KeyChord, reviewing: Bool) -> Command? {
        if reviewing, let id = bound(chord, .review) { return commands[id] }
        return bound(chord, .always).flatMap { commands[$0] }
    }

    private func bound(_ chord: KeyChord, _ layer: KeyLayer) -> CommandID? {
        let slot = Slot(layer: layer, chord: chord)
        if let override = overrides[slot] { return override }
        return defaults[slot]
    }

    public func chords(for id: CommandID, layer: KeyLayer) -> [KeyChord] {
        let kept = (commands[id]?.keys[layer] ?? []).filter { bound($0, layer) == id }
        let added = overrides.filter { $0.key.layer == layer && $0.value == id }.map(\.key.chord)
            .filter { !kept.contains($0) }.sorted { $0.description < $1.description }
        return kept + added
    }

    /// The command that has `chord` in `layer` now, other than `id` (to warn before taking it away).
    public func command(using chord: KeyChord, layer: KeyLayer, otherThan id: CommandID) -> Command? {
        guard let current = bound(chord, layer), current != id else { return nil }
        return commands[current]
    }

    /// Gives `chord` to `id`; a command that had it loses it.
    public func assign(_ chord: KeyChord, layer: KeyLayer, to id: CommandID) {
        let slot = Slot(layer: layer, chord: chord)
        if defaults[slot] == id { overrides.removeValue(forKey: slot) } else { overrides[slot] = .some(id) }
        onKeysChange?()
    }

    public func removeKey(_ chord: KeyChord, layer: KeyLayer, from id: CommandID) {
        guard bound(chord, layer) == id else { return }
        let slot = Slot(layer: layer, chord: chord)
        if defaults[slot] == nil { overrides.removeValue(forKey: slot) } else { overrides[slot] = .some(nil) }
        onKeysChange?()
    }

    public func resetKeys(of id: CommandID) {
        overrides = overrides.filter { $0.value != id && defaults[$0.key] != id }
        onKeysChange?()
    }

    public func resetAllKeys() {
        overrides = [:]
        onKeysChange?()
    }

    public func hasChangedKeys(_ id: CommandID) -> Bool {
        overrides.contains { $0.value == id || defaults[$0.key] == id }
    }

    /// The user's changes, for saving. Setting it replaces them without calling `onKeysChange`.
    public var keyOverrides: [KeyBindingOverride] {
        get {
            overrides.map { KeyBindingOverride(layer: $0.key.layer, chord: $0.key.chord, command: $0.value) }
                .sorted { ($0.layer.rawValue, $0.chord.description) < ($1.layer.rawValue, $1.chord.description) }
        }
        set {
            overrides = Dictionary(newValue.map { (Slot(layer: $0.layer, chord: $0.chord), $0.command) },
                                   uniquingKeysWith: { _, last in last })
        }
    }
}
