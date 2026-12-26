import Foundation

/// Tells what a line is while a program works: a spinner, a position on the way to the end, or text.
/// Bars and spinners are drawn from symbols, which are never read.
public enum LineMeter {
    public enum State: Sendable {
        /// The line has ended.
        case done
        /// The cursor is still in it, and it is seen for the first time or grew.
        case shown
        /// It was drawn again in its place.
        case redrawn
    }

    public enum Meaning: Equatable, Sendable {
        case text(String)
        /// What stands beside the spinner; often nothing.
        case working(String)
        /// `bar` tells bars apart: the words before the number.
        case progress(Int, bar: String, text: String)
    }

    public static func read(_ line: String, _ state: State) -> Meaning {
        let line = line.trimmingCharacters(in: .whitespaces)
        if let match = line.wholeMatch(of: curlTable), let percent = Int(match.1), percent <= 100 {
            return .progress(percent, bar: "", text: "\(percent)%")
        }
        // The titles above curl's table, which is told as percentages.
        if line.hasPrefix("% Total") && line.contains("% Xferd") || line.hasPrefix("Dload  Upload") { return .working("") }
        // curl -# without a known size: "#=O#- #".
        if state != .done, line.count >= 4, line.contains("#"), line.contains(where: { "=O-".contains($0) }), line.allSatisfy({ "#=O- ".contains($0) }) {
            return .working("")
        }
        let (rest, spins) = withoutSpinner(line, state)
        let text = withoutBars(rest), hasBar = text != rest
        if let (percent, before) = position(rest, hasBar: hasBar) {
            // A percentage alone may be part of a sentence, until it is drawn again.
            let bar = withoutBars(before).filter { $0.isLetter || $0.isNumber }
            if state == .redrawn || (state == .shown && (hasBar || spins)) || (hasBar && bar.isEmpty) { return .progress(percent, bar: bar, text: text) }
            return .text(hasBar ? text : line)
        }
        return spins && state != .done ? .working(text) : .text(line)
    }

    // MARK: Spinners

    private static func isSpinner(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1 || character.unicodeScalars.dropFirst().first == "\u{FE0E}", let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2800...0x28FF: return true // Braille
        case 0x25D0...0x25D3, 0x25DC...0x25E1, 0x25F0...0x25F7: return true // parts of circles and squares
        case 0x2190...0x2199, 0x2596...0x259F: return true // turning arrows and blocks
        case 0x2722...0x274B where scalar.value != 0x2728: return true // stars and asterisks
        default: return false
        }
    }

    private static func withoutSpinner(_ line: String, _ state: State) -> (String, Bool) {
        func isTurning(_ word: Substring) -> Bool {
            guard let first = word.first, word.count <= 3 else { return false }
            // Others than Braille also stand in lists and questions, until they are seen turning.
            guard state == .redrawn || word.count == line.count else { return word.allSatisfy { ("\u{2800}"..."\u{28FF}").contains($0) } }
            return word.allSatisfy(isSpinner) || (word.count == 1 && state != .done && "|/-\\".contains(first))
        }
        let words = line.split(separator: " ")
        if let first = words.first, isTurning(first) { return (line.dropFirst(first.count).trimmingCharacters(in: .whitespaces), true) }
        if let last = words.last, isTurning(last) { return (line.dropLast(last.count).trimmingCharacters(in: .whitespaces), true) }
        return (line, false)
    }

    // MARK: Bars and positions

    /// `  % Total    % Received % Xferd` and what follows: percent, sizes, speeds and times.
    nonisolated(unsafe) private static let curlTable = /(\d{1,3})\s+[\d.]+[kMGTP]?\s+\d{1,3}\s+[\d.]+[kMGTP]?\s+\d{1,3}\s+[\d.]+[kMGTP]?\s+[\d.]+[kMGTP]?\s+[\d.]+[kMGTP]?\s+[\d:\-]+\s.*/
    nonisolated(unsafe) private static let framedBar = /[\[(|][#=>\-.*_o \u{2500}-\u{25FF}]{3,}[\])|]/
    nonisolated(unsafe) private static let drawnBar = /[\u{2500}-\u{25FF}]{2,}|\/?-{5,}>?|[=.*]{5,}>?/
    nonisolated(unsafe) private static let hashes = /(^|\s)#+(?=\s|$)/
    nonisolated(unsafe) private static let percentage = /(?:^|[^\d.,])(\d{1,3})(?:[.,]\d+)?\s?%/
    nonisolated(unsafe) private static let sizes = /(\d+(?:\.\d+)?)\s?([kKMGT]?i?B)?\s?\/\s{0,3}(\d+(?:\.\d+)?)\s?([kKMGT]?i?B)\b/
    nonisolated(unsafe) private static let counts = /(\d+)\s?\/\s?(\d+)/

    static func withoutBars(_ text: String) -> String {
        let result = text.replacing(framedBar, with: " ").replacing(drawnBar, with: " ").replacing(hashes, with: " ")
        return result.split(separator: " ").joined(separator: " ")
    }

    /// The percentage, and what stands before it. Sizes count too, as pip and Homebrew print them,
    /// and beside a bar also plain counts, as cargo does.
    private static func position(_ line: String, hasBar: Bool) -> (Int, String)? {
        if let match = line.firstMatch(of: percentage), let value = Int(match.1), value <= 100 {
            return (value, String(line[..<match.1.startIndex]))
        }
        func size(_ number: Substring, _ unit: Substring) -> Double {
            let power = unit.first.flatMap { "BKMGT".firstIndex(of: Character($0.uppercased())) }.map { "BKMGT".distance(from: "BKMGT".startIndex, to: $0) } ?? 0
            return (Double(number) ?? 0) * pow(unit.contains("i") ? 1024 : 1000, Double(power))
        }
        func percent(_ part: Double, _ whole: Double) -> Int? { whole > 0 && part <= whole ? Int(part / whole * 100) : nil }
        if let match = line.firstMatch(of: sizes), let value = percent(size(match.1, match.2 ?? match.4), size(match.3, match.4)) {
            return (value, String(line[..<match.1.startIndex]))
        }
        if hasBar, let match = line.firstMatch(of: counts), let part = Double(match.1), let whole = Double(match.2), let value = percent(part, whole) {
            return (value, String(line[..<match.1.startIndex]))
        }
        return nil
    }
}
