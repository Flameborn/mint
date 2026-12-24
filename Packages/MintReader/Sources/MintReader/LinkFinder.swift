import Foundation
import MintCore
import MintTerminal

/// An address or a file named on the screen.
public struct FoundLink: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case address(URL)
        case file(path: String, line: Int?)
    }

    /// As it is written.
    public var text: String
    public var target: Target
    public var position: ScreenPosition
    /// The program marked it as a link (OSC 8); others were found in the text.
    public var isMarked = false

    /// With the real address where the text says something else: a program can write any text on a link.
    public var title: String {
        if case .address(let url) = target, url.absoluteString != text { return "\(text), \(url.absoluteString)" }
        return text
    }
}

public enum LinkFinder {
    // Output is untrusted: the patterns have no nested repeats, so no line can make them slow.
    nonisolated(unsafe) private static let addresses = /(?:https?|ftp):\/\/[^\s<>"'`\u{2500}-\u{257F}]+|mailto:[^\s<>"'`]+/
    /// A word that could be a path, maybe with :line:column behind it.
    nonisolated(unsafe) private static let files = /([\w.+@%~\-\/]+)((?::\d+)*)/

    /// All links in `rows`, in order. Files count only when they exist; relative ones start in `folder`.
    public static func links(in engine: TerminalEngine, rows range: Range<Int>, folder: String?,
                             exists: (String) -> Bool = FileManager.default.fileExists) -> [FoundLink] {
        var result: [FoundLink] = [], line = "", places: [ScreenPosition] = []
        for (offset, row) in engine.rows(range).enumerated() {
            for (column, cell) in row.cells.enumerated() where !cell.isWideTail {
                for character in cell.text.isEmpty ? " " : cell.text {
                    line.append(character)
                    places.append(ScreenPosition(row: range.lowerBound + offset, column: column))
                }
            }
            if !row.wraps || offset == range.count - 1 {
                result += find(line, places, engine, folder, exists)
                line = ""
                places = []
            }
        }
        return result
    }

    private static func find(_ line: String, _ places: [ScreenPosition], _ engine: TerminalEngine, _ folder: String?,
                             _ exists: (String) -> Bool) -> [FoundLink] {
        let characters = Array(line)
        guard characters.count == places.count, characters.contains(where: { $0 != " " }) else { return [] }
        var found: [(range: Range<Int>, link: FoundLink)] = []
        // Links that programs mark as such (OSC 8).
        var start = 0
        while start < characters.count {
            guard characters[start] != " ", let address = engine.link(at: places[start]) else { start += 1; continue }
            var end = start + 1
            while end < characters.count, engine.link(at: places[end]) == address { end += 1 }
            let text = String(characters[start..<end]).trimmingCharacters(in: .whitespaces)
            if let url = URL(string: address) {
                let target: FoundLink.Target = url.isFileURL ? .file(path: url.path(percentEncoded: false), line: nil) : .address(url)
                found.append((start..<end, FoundLink(text: text, target: target, position: places[start], isMarked: true)))
            }
            start = end
        }
        func offset(_ index: String.Index) -> Int { line.distance(from: line.startIndex, to: index) }
        func add(_ range: Range<Int>, _ target: FoundLink.Target, _ text: String) {
            if !found.contains(where: { $0.range.overlaps(range) }) { found.append((range, FoundLink(text: text, target: target, position: places[range.lowerBound]))) }
        }
        if line.contains(":") {
            for match in line.matches(of: addresses) {
                var text = match.output
                // Punctuation behind an address belongs to the sentence; so does a bracket that was not opened in it.
                while let last = text.last, ".,;:!?".contains(last) || (last == ")" && !text.contains("(")) || (last == "]" && !text.contains("[")) { text.removeLast() }
                if let url = URL(string: String(text)) { add(offset(text.startIndex)..<offset(text.endIndex), .address(url), String(text)) }
            }
        }
        for match in line.matches(of: files) {
            var name = String(match.1)
            if match.2.isEmpty { while name.count > 1, name.last == "." { name.removeLast() } }
            let whole = name + match.2, number = match.2.split(separator: ":").first.flatMap { Int($0) }
            guard name.count > 1, name.contains("/") || name.contains(".") else { continue }
            let path = (name as NSString).expandingTildeInPath
            guard path.hasPrefix("/") || folder != nil else { continue }
            let full = path.hasPrefix("/") ? path : (folder! as NSString).appendingPathComponent(path)
            guard exists(full) else { continue }
            let first = offset(match.range.lowerBound)
            add(first..<first + whole.count, .file(path: (full as NSString).standardizingPath, line: number), whole)
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }.map(\.link)
    }
}
