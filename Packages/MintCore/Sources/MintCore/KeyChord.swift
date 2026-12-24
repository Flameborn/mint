import Foundation

/// A key plus modifiers, independent of AppKit so the settings and tests can use it.
public struct KeyChord: Hashable, Sendable, Codable, CustomStringConvertible {
    public enum Key: Hashable, Sendable, Codable {
        /// A printable character, stored lowercased.
        case character(String)
        case function(Int)
        /// A key on the numeric keypad ("-", "+", "*", "/", "=", "0"..."9", ".", "enter", "clear"), kept apart from the main keys.
        case numpad(String)
        case tab, enter, backspace, forwardDelete, space, escape
        case up, down, left, right, home, end, pageUp, pageDown
    }

    public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let control = Modifiers(rawValue: 1 << 2)
        public static let shift = Modifiers(rawValue: 1 << 3)
    }

    public let key: Key
    public let modifiers: Modifiers

    public init(_ key: Key, _ modifiers: Modifiers = []) {
        if case .character(let c) = key {
            self.key = .character(c.lowercased())
        } else {
            self.key = key
        }
        self.modifiers = modifiers
    }

    /// Human-readable form in plain words, e.g. "Shift+F6", "Cmd+S". Used on screen and by VoiceOver,
    /// so it deliberately avoids symbol glyphs (they are read out awkwardly).
    public var description: String {
        var s = ""
        if modifiers.contains(.control) { s += "Ctrl+" }
        if modifiers.contains(.option) { s += "Option+" }
        if modifiers.contains(.shift) { s += "Shift+" }
        if modifiers.contains(.command) { s += "Cmd+" }
        switch key {
        case .character(let c): s += c == "\\" ? "Backslash" : c.uppercased()
        case .function(let n): s += "F\(n)"
        case .numpad(let c): s += "Numpad " + (Self.numpadNames[c] ?? c)
        case .tab: s += "Tab"
        case .enter: s += "Return"
        case .backspace: s += "Backspace"
        case .forwardDelete: s += "Forward Delete"
        case .space: s += "Space"
        case .escape: s += "Esc"
        case .up: s += "Up"
        case .down: s += "Down"
        case .left: s += "Left"
        case .right: s += "Right"
        case .home: s += "Home"
        case .end: s += "End"
        case .pageUp: s += "Page Up"
        case .pageDown: s += "Page Down"
        }
        return s
    }

    private static let numpadNames = ["-": "Minus", "+": "Plus", "*": "Multiply", "/": "Divide",
                                      ".": "Decimal", "=": "Equals", ",": "Comma",
                                      "enter": "Enter", "clear": "Clear"]

    /// Reads a key written the way `description` writes it ("Cmd+Shift+L", "Option+F5",
    /// "Ctrl+Page Down", "Numpad Plus"); also "Alt", "Command", "Control", "Enter", "Escape".
    /// nil when it names no key.
    public init?(parsing text: String) {
        var parts = text.split(separator: "+", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        // "Cmd++" and "Numpad +": a plus as the key itself.
        if parts.count >= 2, parts.last == "", parts[parts.count - 2] == "" { parts.removeLast(2); parts.append("+") }
        guard let keyName = parts.popLast(), !keyName.isEmpty else { return nil }
        var modifiers: Modifiers = []
        for part in parts {
            switch part.lowercased() {
            case "cmd", "command": modifiers.insert(.command)
            case "option", "opt", "alt": modifiers.insert(.option)
            case "ctrl", "control": modifiers.insert(.control)
            case "shift": modifiers.insert(.shift)
            default: return nil
            }
        }
        let lower = keyName.lowercased()
        let named: [String: Key] = ["tab": .tab, "return": .enter, "enter": .enter, "backspace": .backspace,
                                    "forward delete": .forwardDelete, "delete": .forwardDelete, "space": .space,
                                    "esc": .escape, "escape": .escape, "up": .up, "down": .down, "left": .left,
                                    "right": .right, "home": .home, "end": .end, "page up": .pageUp, "page down": .pageDown,
                                    "backslash": .character("\\")]
        if let key = named[lower] {
            self.init(key, modifiers)
        } else if lower.hasPrefix("f"), let n = Int(lower.dropFirst()), (1...20).contains(n) {
            self.init(.function(n), modifiers)
        } else if lower.hasPrefix("numpad ") {
            let name = String(keyName.dropFirst(7))
            if let symbol = Self.numpadNames.first(where: { $0.value.lowercased() == name.lowercased() })?.key {
                self.init(.numpad(symbol), modifiers)
            } else if name.count == 1 {
                self.init(.numpad(name), modifiers)
            } else {
                return nil
            }
        } else if keyName.count == 1 {
            self.init(.character(keyName), modifiers)
        } else {
            return nil
        }
    }
}
