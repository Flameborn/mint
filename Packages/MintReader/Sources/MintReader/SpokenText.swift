import Foundation
import MintCore

/// Turns what is on the screen into words a voice reads well.
public struct SpokenText: Sendable {
    public var symbols: SymbolLevel
    public var countsRepeated: Bool
    public var saysCapitals: Bool
    public var emoji: EmojiReading
    private let pronunciations: [Pronunciation]

    public init(_ settings: MintSettings = MintSettings()) {
        symbols = !settings.saysSymbols ? .none : settings.readsCode ? .all : settings.symbols
        emoji = settings.emoji
        countsRepeated = settings.countsRepeatedSymbols
        saysCapitals = settings.saysCapitals
        pronunciations = settings.pronunciations.filter { !$0.text.isEmpty }
    }

    /// A line or part of one; empty when nothing in it can be spoken.
    public func line(_ text: String) -> String {
        var text = pronounced(text)
        // Homebrew and others start their headings with an arrow.
        if symbols != .all, let arrow = text.prefixMatch(of: /\s*[=\-]{2,}>\s+/) { text.removeSubrange(arrow.range) }
        var result = ""
        var index = text.startIndex
        func add(_ word: String) {
            if !result.isEmpty, result.last != " " { result += " " }
            result += word + " "
        }
        while index < text.endIndex {
            let character = text[index]
            var end = text.index(after: index), count = 1
            while end < text.endIndex, text[end] == character { end = text.index(after: end); count += 1 }
            defer { index = end }
            if character.isWhitespace {
                if !result.isEmpty, result.last != " " { result += " " }
            } else if emoji != .voice, Self.isEmoji(character) {
                if emoji == .names { add((count > 1 ? "\(count) " : "") + Self.unicodeName(character)) } else if !result.isEmpty, result.last != " " { result += " " }
            } else if Self.isDecoration(character) {
                if !result.isEmpty, result.last != " " { result += " " }
            } else if let name = Self.name(character) {
                if symbols == .none, !Self.pausing.contains(character) || (countsRepeated && count >= 4) {
                    // Left out here, because voices say some symbols by themselves ("greater than").
                    if Self.outcomes.contains(name) { add(name) } else if !result.isEmpty, result.last != " " { result += " " }
                } else if countsRepeated, count >= 4 {
                    add("\(count) \(name)")
                } else if symbols == .all || (symbols == .some && !Self.pausing.contains(character)) {
                    for _ in 0..<count { add(name) }
                } else {
                    result += String(repeating: character, count: count)
                }
            } else {
                result += String(repeating: character, count: count)
            }
        }
        result = result.trimmingCharacters(in: .whitespaces)
        // Only punctuation the voice stays silent on is nothing to say.
        return result.contains { $0.isLetter || $0.isNumber || !$0.isASCII } ? result : symbols == .none ? "" : result
    }

    /// What a key asked for: when there is nothing but symbols, they are named even if they are left out elsewhere.
    public func answer(_ text: String) -> String {
        let said = line(text)
        guard said.isEmpty, symbols == .none else { return said }
        var all = self
        all.symbols = .all
        return all.line(text)
    }

    /// The user's own words put in, in one pass: what was put in is not looked at again.
    private func pronounced(_ text: String) -> String {
        guard !pronunciations.isEmpty else { return text }
        func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        func next(_ rule: Pronunciation, from start: String.Index) -> Range<String.Index>? {
            var start = start
            while let found = text.range(of: rule.text, options: rule.ignoresCase ? .caseInsensitive : [], range: start..<text.endIndex) {
                let isInside = found.lowerBound > text.startIndex && isWord(text[text.index(before: found.lowerBound)]) && isWord(text[found.lowerBound])
                    || found.upperBound < text.endIndex && isWord(text[found.upperBound]) && isWord(text[text.index(before: found.upperBound)])
                if !rule.isWholeWord || !isInside { return found }
                start = text.index(after: found.lowerBound)
            }
            return nil
        }
        var waiting = pronunciations.compactMap { rule in next(rule, from: text.startIndex).map { (rule: rule, range: $0) } }
        var result = "", index = text.startIndex
        // The first in the line, and of those that start together the longest.
        while let hit = waiting.min(by: { ($0.range.lowerBound, $1.range.upperBound) < ($1.range.lowerBound, $0.range.upperBound) }) {
            result += text[index..<hit.range.lowerBound]
            // Apart from its neighbours, or "->x" would be said as one word.
            result += " " + hit.rule.spoken + " "
            index = hit.range.upperBound
            waiting = waiting.compactMap { item in item.range.lowerBound >= index ? item : next(item.rule, from: index).map { (item.rule, $0) } }
        }
        return result + text[index...]
    }

    /// One character by name, for typing and reviewing by character.
    public func character(_ text: String) -> String {
        guard let character = text.first else { return "blank" }
        if character == " " || character == "\u{A0}" { return "space" }
        // A symbol the user named; letters keep their names, or "a" could not be spelled.
        if !character.isLetter, !character.isNumber, let own = pronunciations.first(where: { $0.text == String(character) }), !own.spoken.isEmpty { return own.spoken }
        if let name = Self.name(character) { return name }
        if Self.isDecoration(character) { return Self.unicodeName(character) }
        if emoji != .voice, Self.isEmoji(character) { return Self.unicodeName(character) }
        if saysCapitals, character.isUppercase { return "cap \(character)" }
        return text
    }

    public func phonetic(_ text: String) -> String {
        guard let character = text.first else { return "blank" }
        guard let word = Self.alphabet[Character(character.lowercased())] else { return self.character(text) }
        return character.isUppercase ? "cap \(word)" : word
    }

    /// Letter by letter.
    public func spelled(_ text: String) -> String { text.map { character(String($0)) }.joined(separator: ", ") }

    static func isEmoji(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first?.properties else { return false }
        return first.isEmojiPresentation || (first.isEmoji && character.unicodeScalars.contains("\u{FE0F}"))
    }

    /// Also when a character asks to be drawn as text, as the check marks of Homebrew do.
    private static func name(_ character: Character) -> String? {
        if let name = names[character] { return name }
        guard character.unicodeScalars.count == 2, character.unicodeScalars.last == "\u{FE0E}", let first = character.unicodeScalars.first else { return nil }
        return names[Character(first)]
    }

    private static func unicodeName(_ character: Character) -> String {
        character.unicodeScalars.first?.properties.name?.lowercased() ?? "symbol"
    }

    /// Lines, blocks and icons programs draw with: they are read as a pause.
    static func isDecoration(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return true }
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F: return true
        case 0x2022: return true // bullets of lists
        case 0x2722...0x274B where scalar.value != 0x2728: return true // stars and asterisks, used for spinners
        case 0x2400...0x2426: return true // control pictures
        case 0x2500...0x259F: return true // box drawing and blocks
        case 0x2800...0x28FF: return true // Braille patterns, used for spinners and graphs
        case 0x25A0...0x25FF, 0x2B00...0x2BFF: return true // shapes
        case 0xE000...0xF8FF, 0xF0000...0x10FFFD: return true // private use: Powerline and icon fonts
        default: return false
        }
    }

    /// Left to the voice at the levels "some" and "none": it makes the pauses and intonation from them.
    private static let pausing: Set<Character> = [".", ",", ";", ":", "?", "!", "'", "\"", "(", ")"]

    /// Said at every level: test runners tell with these alone what passed.
    private static let outcomes: Set<String> = ["check mark", "cross"]

    static let names: [Character: String] = [
        "!": "bang", "\"": "quote", "#": "number", "$": "dollar", "%": "percent", "&": "and", "'": "tick",
        "(": "left paren", ")": "right paren", "*": "star", "+": "plus", ",": "comma", "-": "dash", ".": "dot",
        "/": "slash", ":": "colon", ";": "semi", "<": "less", "=": "equals", ">": "greater", "?": "question", "@": "at",
        "[": "left bracket", "\\": "backslash", "]": "right bracket", "^": "caret", "_": "line", "`": "grave",
        "{": "left brace", "|": "bar", "}": "right brace", "~": "tilde",
        // Test runners, build tools and prompts print these; many voices are silent on them.
        "\u{2713}": "check mark", "\u{2714}": "check mark", "\u{2715}": "cross", "\u{2716}": "cross", "\u{2717}": "cross", "\u{2718}": "cross",
        "\u{2190}": "left arrow", "\u{2191}": "up arrow", "\u{2192}": "right arrow", "\u{2193}": "down arrow", "\u{276F}": "greater",
    ]

    private static let alphabet: [Character: String] = [
        "a": "alpha", "b": "bravo", "c": "charlie", "d": "delta", "e": "echo", "f": "foxtrot", "g": "golf", "h": "hotel",
        "i": "india", "j": "juliett", "k": "kilo", "l": "lima", "m": "mike", "n": "november", "o": "oscar", "p": "papa",
        "q": "quebec", "r": "romeo", "s": "sierra", "t": "tango", "u": "uniform", "v": "victor", "w": "whiskey",
        "x": "x-ray", "y": "yankee", "z": "zulu",
    ]
}

/// Colours and text styles in words.
public enum StyleNames {
    private static let palette = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white", "grey", "bright red",
                                  "bright green", "bright yellow", "bright blue", "bright magenta", "bright cyan", "bright white"]
    private static let named: [(String, Int, Int, Int)] = [
        ("black", 0, 0, 0), ("dark grey", 70, 70, 70), ("grey", 128, 128, 128), ("light grey", 200, 200, 200), ("white", 255, 255, 255),
        ("dark red", 120, 0, 0), ("red", 220, 30, 30), ("light red", 255, 130, 130), ("pink", 255, 175, 200),
        ("brown", 130, 75, 30), ("orange", 255, 140, 0), ("peach", 255, 200, 160), ("yellow", 240, 230, 40), ("light yellow", 250, 245, 160),
        ("olive", 125, 125, 0), ("dark green", 0, 95, 0), ("green", 30, 190, 40), ("light green", 150, 240, 150),
        ("teal", 0, 125, 125), ("cyan", 40, 215, 225), ("light cyan", 170, 240, 245), ("dark blue", 0, 0, 125), ("blue", 40, 80, 230),
        ("light blue", 130, 180, 250), ("purple", 125, 40, 165), ("violet", 180, 130, 245), ("magenta", 225, 40, 215),
    ]

    public static func name(_ color: ScreenColor) -> String {
        switch color {
        case .standard: return "default"
        case .palette(let n) where n < 16: return palette[Int(n)]
        case .palette(let n) where n >= 232: return nearest(8 + (Int(n) - 232) * 10, 8 + (Int(n) - 232) * 10, 8 + (Int(n) - 232) * 10)
        case .palette(let n):
            let steps = [0, 95, 135, 175, 215, 255], n = Int(n) - 16
            return nearest(steps[n / 36], steps[n / 6 % 6], steps[n % 6])
        case .rgb(let r, let g, let b): return nearest(Int(r), Int(g), Int(b))
        }
    }

    private static func nearest(_ r: Int, _ g: Int, _ b: Int) -> String {
        // Weighted roughly by how strongly each part is seen.
        named.min { a, c in
            func distance(_ x: (String, Int, Int, Int)) -> Int { 3 * (x.1 - r) * (x.1 - r) + 4 * (x.2 - g) * (x.2 - g) + 2 * (x.3 - b) * (x.3 - b) }
            return distance(a) < distance(c)
        }!.0
    }

    /// "bold, red on blue", or "plain text".
    public static func describe(_ style: ScreenStyle) -> String {
        var parts: [String] = []
        let flags: [(ScreenStyle.Flags, String)] = [(.bold, "bold"), (.faint, "faint"), (.italic, "italic"), (.underline, "underlined"),
                                                    (.strikethrough, "struck through"), (.blink, "blinking"), (.invisible, "invisible"),
                                                    (.overline, "overlined"), (.inverse, "inverse")]
        for (flag, name) in flags where style.flags.contains(flag) { parts.append(name) }
        switch (style.text, style.background) {
        case (.standard, .standard): break
        case (let text, .standard): parts.append(name(text))
        case (let text, let background): parts.append("\(name(text)) on \(name(background))")
        }
        return parts.isEmpty ? "plain text" : parts.joined(separator: ", ")
    }
}

/// Tells how far lines are indented, when it changes.
public struct Indentation: Sendable {
    private var last = 0
    public init() {}

    /// "indent 4", "no indent", or empty.
    public mutating func change(to spaces: Int) -> String {
        defer { last = spaces }
        return spaces == last ? "" : spaces == 0 ? "no indent" : "indent \(spaces)"
    }

    public static func of(_ text: String) -> Int { text.prefix { $0 == " " }.count }
}
