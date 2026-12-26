import Foundation

/// Things that happen in a terminal and can have a sound and words of their own.
public enum FeedbackEvent: String, Codable, Sendable, CaseIterable {
    case bell, success, failure, longCommand, otherTab, edge, suggestion, completions

    public var title: String {
        switch self {
        case .bell: "Bell"
        case .success: "A command succeeded"
        case .failure: "A command failed"
        case .longCommand: "A long command ended while you were elsewhere"
        case .otherTab: "New output in another tab or pane"
        case .edge: "The review cursor is at an edge"
        case .suggestion: "The shell suggests a command"
        case .completions: "The completion list opened"
        }
    }

    public var standard: Feedback {
        switch self {
        case .bell: Feedback(sound: Feedback.alert)
        case .longCommand: Feedback(sound: "Glass", text: "{command} ended, exit status {status}, after {duration}")
        case .suggestion: Feedback(sound: "Tink", volume: 0.3)
        default: Feedback()
        }
    }
}

public struct Feedback: Codable, Sendable, Equatable {
    /// The Mac's own alert sound, as chosen in System Settings.
    public static let alert = "alert"
    /// Empty for none, `alert`, the name of a macOS sound, or the path of a file.
    public var sound = ""
    public var volume = 1.0
    /// Spoken, when not empty; may hold {command}, {status} and {duration}.
    public var text = ""

    public init(sound: String = "", volume: Double = 1, text: String = "") {
        self.sound = sound
        self.volume = volume
        self.text = text
    }
}

/// Settings that differ while a program runs.
public struct ProgramRule: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    /// The program's name as `ps` shows it ("vim"), or a shell's.
    public var program = ""
    /// Nil: as everywhere.
    public var speaksOutput: Bool?
    public var keyEcho: KeyEcho?
    public var symbols: SymbolLevel?
    public var tracksHighlight: Bool?
    public var readsCode: Bool?
    public init() {}
}

/// What a program gets instead of a key.
public struct KeyReplacement: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    public var isEnabled = true
    /// The key that is pressed.
    public var key: KeyChord?
    /// Only while this program runs; empty for any.
    public var program = ""
    public var sendsText = false
    /// Sent one after the other.
    public var keys: [KeyChord] = []
    /// With "\\e", "\\r", "\\n", "\\t", "\\x1b" and "\\\\" for what cannot be typed into a field.
    public var text = ""
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? id
        isEnabled = (try? c.decode(Bool.self, forKey: .isEnabled)) ?? isEnabled
        key = try? c.decode(KeyChord.self, forKey: .key)
        program = (try? c.decode(String.self, forKey: .program)) ?? program
        sendsText = (try? c.decode(Bool.self, forKey: .sendsText)) ?? sendsText
        keys = (try? c.decode([KeyChord].self, forKey: .keys)) ?? keys
        text = (try? c.decode(String.self, forKey: .text)) ?? text
    }

    public var isComplete: Bool { key != nil && (sendsText ? !text.isEmpty : !keys.isEmpty) }

    public static func bytes(_ text: String) -> Data {
        var result = Data(), rest = Substring(text)
        while let character = rest.popFirst() {
            guard character == "\\", let next = rest.first else {
                result.append(contentsOf: String(character).utf8)
                continue
            }
            let single: [Character: UInt8] = ["e": 0x1b, "r": 0x0d, "n": 0x0a, "t": 0x09, "\\": 0x5c]
            if let byte = single[next] {
                result.append(byte)
                rest.removeFirst()
            } else if next == "x", rest.count >= 3, let byte = UInt8(rest.dropFirst().prefix(2), radix: 16), !rest.dropFirst().prefix(2).contains("+") {
                result.append(byte)
                rest.removeFirst(3)
            } else {
                result.append(0x5c)
            }
        }
        return result
    }
}

/// A command that Mint types with Return when its key is pressed. The key is in `keyBindings`, as for
/// every command of Mint.
public struct SentCommand: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    /// Empty: it is called by its text.
    public var name = ""
    public var text = ""
    /// While a program runs, it gets the text; otherwise only an empty prompt does.
    public var alsoToPrograms = false
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? id
        name = (try? c.decode(String.self, forKey: .name)) ?? name
        text = (try? c.decode(String.self, forKey: .text)) ?? text
        alsoToPrograms = (try? c.decode(Bool.self, forKey: .alsoToPrograms)) ?? alsoToPrograms
    }

    public var title: String { !name.isEmpty ? name : !text.isEmpty ? text : "New command" }
}

/// Something to do when a program prints a line that matches.
public struct Trigger: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    public var name = ""
    public var isEnabled = true
    public var pattern = ""
    public var isRegex = false
    public var ignoresCase = true
    /// Only while this program runs; empty for any.
    public var program = ""
    /// Only lines with text of this colour ("red"); empty for any.
    public var color = ""
    // What to do
    public var sound = ""
    /// Spoken in place of the line; $0 is what matched, $1 the first group.
    public var speaks = ""
    /// Nothing is said of the line itself.
    public var silences = false
    public var notifies = false
    /// Typed into the program after asking.
    public var types = ""
    /// The review cursor can jump to the line.
    public var marks = false
    public init() {}

    /// Missing fields keep their defaults: one new field must not cost the user all triggers.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<Trigger, T>, _ t: inout Trigger) {
            if let value = try? c.decode(T.self, forKey: key) { t[keyPath: path] = value }
        }
        var t = Trigger()
        read(.id, \.id, &t)
        read(.name, \.name, &t)
        read(.isEnabled, \.isEnabled, &t)
        read(.pattern, \.pattern, &t)
        read(.isRegex, \.isRegex, &t)
        read(.ignoresCase, \.ignoresCase, &t)
        read(.program, \.program, &t)
        read(.color, \.color, &t)
        read(.sound, \.sound, &t)
        read(.speaks, \.speaks, &t)
        read(.silences, \.silences, &t)
        read(.notifies, \.notifies, &t)
        read(.types, \.types, &t)
        read(.marks, \.marks, &t)
        self = t
    }
}

/// How a word or symbol is said.
public struct Pronunciation: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    /// As it is on the screen.
    public var text = ""
    /// Empty: it is not said at all.
    public var spoken = ""
    /// Not inside a longer word.
    public var isWholeWord = true
    public var ignoresCase = true

    public init(_ text: String = "", _ spoken: String = "", isWholeWord: Bool = true, ignoresCase: Bool = true) {
        self.text = text
        self.spoken = spoken
        self.isWholeWord = isWholeWord
        self.ignoresCase = ignoresCase
    }
}

/// How progress bars and percentages are told.
public enum ProgressReading: String, Codable, Sendable, CaseIterable {
    case none, tenPercent, tones, lines
}

/// Which colours of a line are said before it.
public enum ColorReading: String, Codable, Sendable, CaseIterable {
    case none, problems, all
}

extension MintSettings {
    public func feedback(_ event: FeedbackEvent) -> Feedback { feedback[event.rawValue] ?? event.standard }

    /// One for this program goes before one for all.
    public func keyReplacement(for key: KeyChord, in program: String) -> KeyReplacement? {
        let all = keyReplacements.filter { $0.isEnabled && $0.isComplete && $0.key == key }
        return all.first { !$0.program.isEmpty && $0.program.caseInsensitiveCompare(program) == .orderedSame } ?? all.first { $0.program.isEmpty }
    }

    /// As they are while `program` runs.
    public func effective(for program: String) -> MintSettings {
        var s = self
        for rule in programRules where rule.program.caseInsensitiveCompare(program) == .orderedSame {
            if let v = rule.speaksOutput { s.speaksOutput = v }
            if let v = rule.keyEcho { s.keyEcho = v }
            if let v = rule.symbols { s.symbols = v }
            if let v = rule.tracksHighlight { s.tracksHighlight = v }
            if let v = rule.readsCode { s.readsCode = v }
        }
        return s
    }
}
