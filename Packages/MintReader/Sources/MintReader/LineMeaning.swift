import Foundation
import MintCore

/// Finds a percentage in a line, as progress bars print it.
public enum Percentage {
    public static func find(_ text: String) -> Int? {
        guard text.contains("%"), let match = text.firstMatch(of: /(?:^|[^\d.,])(\d{1,3})(?:[.,]\d+)?\s?%/), let value = Int(match.1), value <= 100 else { return nil }
        return value
    }
}

/// When a percentage is worth telling: each ten, once, for each bar apart.
public struct ProgressSteps: Sendable {
    private var last: [String: Int] = [:]
    public init() {}

    /// The percentage to say, or nil. `bar` tells bars apart: the text before the number.
    public mutating func step(_ percent: Int, bar: String = "", size: Int = 10) -> Int? {
        let step = percent / size
        let before = last[bar]
        if last.count > 100 { last = [:] }
        last[bar] = step
        // A first look at something under way says where it is; one that starts says nothing.
        guard let before else { return step == 0 ? nil : percent }
        return step == before ? nil : percent
    }
}

public enum Severity: Sendable {
    case error, warning

    /// By the words programs use, or by red and yellow text.
    public init?(_ row: ScreenRow) {
        // Prompts and commands are often coloured; they are no output.
        let cells = row.cells.filter { $0.content == .output && !$0.text.isEmpty && $0.text != " " }
        guard !cells.isEmpty else { return nil }
        let text = row.text()
        if text.contains(/\b(?i:errors?|fatal|failed|failure|exception|panic)\b/), !text.contains(/\b(?i:0|no) (?i:errors?|failures?|failed)\b/) {
            self = .error
        } else if cells.contains(where: { StyleNames.name($0.style.text).contains("red") }) {
            self = .error
        } else if text.contains(/\b(?i:warnings?)\b/), !text.contains(/\b(?i:0|no) (?i:warnings?)\b/) {
            self = .warning
        } else if cells.contains(where: { StyleNames.name($0.style.text).contains("yellow") }) {
            self = .warning
        } else {
            return nil
        }
    }
}

/// Triggers with their patterns ready to use.
public struct TriggerSet: Sendable {
    public struct Hit: Sendable, Equatable {
        public var trigger: Trigger
        /// `speaks` with what matched put in.
        public var spoken: String
    }

    private let ready: [(trigger: Trigger, regex: NSRegularExpression)]
    public var isEmpty: Bool { ready.isEmpty }

    public init(_ triggers: [Trigger]) {
        ready = triggers.compactMap { trigger in
            guard trigger.isEnabled, !trigger.pattern.isEmpty, let regex = Self.regex(trigger) else { return nil }
            return (trigger, regex)
        }
    }

    /// Nil when the pattern is not a valid regular expression.
    public static func regex(_ trigger: Trigger) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: trigger.isRegex ? trigger.pattern : NSRegularExpression.escapedPattern(for: trigger.pattern),
                                 options: trigger.ignoresCase ? .caseInsensitive : [])
    }

    public func hits(_ line: Spoken, program: String) -> [Hit] {
        guard !ready.isEmpty else { return [] }
        // Longer lines are data, not messages; a costly pattern could stall on them.
        let text = String(line.text.prefix(2000)), range = NSRange(text.startIndex..., in: text)
        return ready.compactMap { trigger, regex in
            if !trigger.program.isEmpty, trigger.program.caseInsensitiveCompare(program) != .orderedSame { return nil }
            if !trigger.color.isEmpty, !(line.color.map { StyleNames.name($0).contains(trigger.color) } ?? false) { return nil }
            guard let match = regex.firstMatch(in: text, range: range) else { return nil }
            return Hit(trigger: trigger, spoken: Self.fill(trigger.speaks, match, text))
        }
    }

    private static func fill(_ template: String, _ match: NSTextCheckingResult, _ text: String) -> String {
        var result = ""
        var rest = Substring(template)
        while let dollar = rest.firstIndex(of: "$") {
            result += rest[..<dollar]
            let next = rest.index(after: dollar)
            if next < rest.endIndex, let number = rest[next].wholeNumberValue {
                if number < match.numberOfRanges, let range = Range(match.range(at: number), in: text) { result += text[range] }
                rest = rest[rest.index(after: next)...]
            } else {
                result += "$"
                rest = rest[next...]
            }
        }
        return result + rest
    }
}
