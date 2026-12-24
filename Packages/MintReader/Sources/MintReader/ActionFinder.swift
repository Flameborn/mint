import Foundation
import MintCore
import MintTerminal

/// What the action key can do something with.
public enum ActionTarget: Equatable, Sendable {
    case address(URL)
    case folder(String)
    case file(path: String, line: Int?)
    /// A command that was run before.
    case command(String)
    /// A commit of the Git repository the command ran in.
    case commit(String)
    /// On the server that ssh is connected to.
    case serverFolder(String)
    case serverFile(path: String, line: Int?)

    var onServer: ActionTarget {
        switch self {
        case .folder(let path): .serverFolder(path)
        case .file(let path, let line): .serverFile(path: path, line: line)
        default: self
        }
    }
}

public struct FoundAction: Equatable, Sendable {
    /// As it is written on the screen.
    public var text: String
    public var target: ActionTarget
    public var position: ScreenPosition

    public init(text: String, target: ActionTarget, position: ScreenPosition) {
        self.text = text
        self.target = target
        self.position = position
    }
}

/// Finds files, folders, addresses and commits in a line of output. Unlike `LinkFinder` it also takes
/// bare names, as `ls` prints them, and names with spaces. That is only right for a line the
/// user points at: elsewhere any word that happens to be a file's name would count.
public struct ActionFinder {
    /// Where relative names can start, most likely first.
    public var folders: [String]
    public var repository: String?
    /// False for output of another computer (ssh): its names mean nothing here.
    public var isLocal: Bool
    /// The home folder on a server; nil for this Mac.
    var serverHome: String?
    /// Nil when nothing is there, else whether it is a folder.
    var isFolder: (String) -> Bool?

    // Output is untrusted: no nested repeats, so no line can make these slow.
    nonisolated(unsafe) private static let place = /^(.+?):(\d+)(?::\d+)?(?::.*)?$/
    nonisolated(unsafe) private static let placeInBrackets = /^(.+?)\((\d+)(?:,\d+)?\).*$/
    nonisolated(unsafe) private static let pythonLine = /^["',]*\s*line (\d+)/
    nonisolated(unsafe) private static let hash = /^[0-9a-f]{7,40}$/
    private static let mostWords = 8

    public init(folders: [String], repository: String? = nil, isLocal: Bool = true, serverHome: String? = nil, isFolder: @escaping (String) -> Bool? = ActionFinder.onDisk) {
        self.folders = folders
        self.repository = repository
        self.isLocal = isLocal
        self.serverHome = serverHome
        self.isFolder = isFolder
    }

    public static func onDisk(_ path: String) -> Bool? {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) ? isFolder.boolValue : nil
    }

    /// For the output of `command`, run in `folder`, in a line below `headers` (nearest first), such as
    /// the "src:" that `ls` writes over each of several folders.
    /// With `serverHome` all of it is on a server, and `isFolder` has to know about its disk.
    public init(command: String, folder: String?, headers: [String], serverHome: String? = nil, isFolder: @escaping (String) -> Bool? = ActionFinder.onDisk) {
        let words = Self.words(command)
        let program = words.first.map { ($0 as NSString).lastPathComponent } ?? ""
        let isLocal = !["ssh", "mosh", "et", "telnet", "sftp"].contains(program)
        var folders: [String] = [], repository: String?
        if isLocal, let folder {
            func full(_ name: String) -> String { ActionFinder.path(name, in: folder, serverHome) }
            for header in headers where header.count > 1 && header.hasSuffix(":") {
                let path = full(String(header.dropLast()))
                if isFolder(path) == true {
                    folders.append(path)
                    break
                }
            }
            folders += words.dropFirst().filter { !$0.hasPrefix("-") }.map(full).filter { isFolder($0) == true }
            folders.append(folder)
            var up = folder
            while true {
                if isFolder((up as NSString).appendingPathComponent(".git")) != nil {
                    repository = up
                    folders.append(up)
                    break
                }
                let parent = (up as NSString).deletingLastPathComponent
                if parent == up || parent.isEmpty { break }
                up = parent
            }
        }
        var seen = Set<String>()
        self.init(folders: folders.filter { seen.insert($0).inserted }, repository: repository, isLocal: isLocal, serverHome: serverHome, isFolder: isFolder)
    }

    private static func path(_ name: String, in folder: String, _ serverHome: String?) -> String {
        if let serverHome {
            // Foundation would look at this Mac's folders.
            let name = name == "~" ? serverHome : name.hasPrefix("~/") ? serverHome + name.dropFirst() : name
            var parts: [Substring] = []
            for part in (name.hasPrefix("/") ? name : folder + "/" + name).split(separator: "/") where part != "." {
                if part == ".." { _ = parts.popLast() } else { parts.append(part) }
            }
            return "/" + parts.joined(separator: "/")
        }
        let name = (name as NSString).expandingTildeInPath
        return ((name.hasPrefix("/") ? name : (folder as NSString).appendingPathComponent(name)) as NSString).standardizingPath
    }

    /// The words of a simple command line, without quotes and backslashes.
    public static func words(_ command: String) -> [String] {
        var words: [String] = [], word = "", isWord = false, quote: Character?, isEscaped = false
        for c in command {
            if isEscaped { word.append(c); isEscaped = false; continue }
            if let open = quote {
                if c == open { quote = nil } else { word.append(c) }
                continue
            }
            switch c {
            case "\\": isEscaped = true; isWord = true
            case "'", "\"": quote = c; isWord = true
            case " ", "\t", "\n", ";", "|", "&":
                if isWord { words.append(word) }
                word = ""
                isWord = false
            default: word.append(c); isWord = true
            }
        }
        if isWord { words.append(word) }
        return words
    }

    // MARK: Finding

    /// Everything in the line, in order. `characters` and `places` belong together.
    public func all(_ characters: [Character], _ places: [ScreenPosition], links: [FoundLink]) -> [FoundAction] {
        var taken: [(range: Range<Int>, action: FoundAction)] = []
        for link in links {
            guard let start = places.firstIndex(of: link.position) else { continue }
            let target: ActionTarget
            switch link.target {
            case .address(let url): target = .address(url)
            case .file(let path, let line):
                // A name with spaces can hide a shorter one; what is written plainly is looked for below.
                guard link.isMarked, isLocal, let isFolder = isFolder(path) else { continue }
                target = isFolder ? .folder(path) : .file(path: path, line: line)
            }
            taken.append((start..<min(characters.count, start + link.text.count), FoundAction(text: link.text, target: target, position: link.position)))
        }
        var words: [Range<Int>] = [], start: Int?
        for i in 0...characters.count {
            let isText = i < characters.count && characters[i] != " " && !taken.contains { $0.range.contains(i) }
            if isText, start == nil { start = i }
            if !isText, let from = start {
                words.append(from..<i)
                start = nil
            }
        }
        var index = 0
        while index < min(words.count, 200) {
            var length = 1, found: FoundAction?
            // The longest name first: "My Notes.txt" before "My".
            for count in stride(from: min(Self.mostWords, words.count - index), through: 1, by: -1) {
                let range = words[index].lowerBound..<words[index + count - 1].upperBound
                if taken.contains(where: { $0.range.overlaps(range) }) { continue }
                if let target = target(String(characters[range]), after: String(characters[range.upperBound...].prefix(20))) {
                    found = FoundAction(text: target.text, target: target.target, position: places[range.lowerBound + target.offset])
                    length = count
                    break
                }
            }
            if let found { taken.append((words[index].lowerBound..<words[index + length - 1].upperBound, found)) }
            index += length
        }
        return taken.sorted { $0.range.lowerBound < $1.range.lowerBound }.map { _, found in
            var found = found
            if serverHome != nil { found.target = found.target.onServer }
            return found
        }
    }

    private func target(_ whole: String, after: String) -> (text: String, offset: Int, target: ActionTarget)? {
        if whole.wholeMatch(of: Self.hash) != nil, whole.contains(where: \.isNumber), whole.contains(where: \.isLetter), repository != nil {
            return (whole, 0, .commit(whole))
        }
        guard isLocal else { return nil }
        if let isFolder = find(whole) { return (whole, 0, isFolder.isFolder ? .folder(isFolder.path) : .file(path: isFolder.path, line: Self.line(after))) }
        // Quotes, brackets and the punctuation of the sentence around it.
        let text = whole.drop { "([{<\"'`".contains($0) }, offset = whole.count - text.count
        var name = text
        while let last = name.last, ")]}>\"'`,;:.!?".contains(last) { name.removeLast() }
        if !name.isEmpty, name.count < whole.count, let found = find(String(name)) {
            return (String(name), offset, found.isFolder ? .folder(found.path) : .file(path: found.path, line: Self.line(after)))
        }
        for match in [text.firstMatch(of: Self.place)?.output, text.firstMatch(of: Self.placeInBrackets)?.output] {
            if let match, let found = find(String(match.1)), !found.isFolder { return (String(match.1), offset, .file(path: found.path, line: Int(match.2))) }
        }
        // grep without line numbers: "name:text".
        if let colon = text.firstIndex(of: ":"), let found = find(String(text[..<colon])) {
            return (String(text[..<colon]), offset, found.isFolder ? .folder(found.path) : .file(path: found.path, line: nil))
        }
        return nil
    }

    /// Python writes: File "x.py", line 12.
    private static func line(_ after: String) -> Int? { after.firstMatch(of: pythonLine).flatMap { Int($0.1) } }

    private func find(_ name: String) -> (path: String, isFolder: Bool)? {
        guard !name.isEmpty, name.count < 1024, name.contains(where: { $0 != "." && $0 != "/" }) || ["/", "..", "../.."].contains(name) else { return nil }
        var names = [name]
        // ls -F marks programs, links and others behind the name.
        if let last = name.last, "*@|=".contains(last), name.count > 1 { names.append(String(name.dropLast())) }
        if name.contains("\\") { names.append(name.replacingOccurrences(of: "\\", with: "")) }
        // git diff writes a/ and b/ before its paths.
        if name.hasPrefix("a/") || name.hasPrefix("b/") { names.append(String(name.dropFirst(2))) }
        for name in names {
            if name.hasPrefix("/") || name.hasPrefix("~") {
                let path = Self.path(name, in: "/", serverHome)
                if path.hasPrefix("/"), let isFolder = isFolder(path) { return (path, isFolder) }
            } else {
                for folder in folders {
                    let path = Self.path(name, in: folder, serverHome)
                    if let isFolder = isFolder(path) { return (path, isFolder) }
                }
            }
        }
        return nil
    }
}

extension ReviewCursor {
    /// A line as it was printed, joined where it wrapped, with the place of each character.
    private func wholeLine(_ index: Int) -> (rows: Range<Int>, characters: [Character], places: [ScreenPosition]) {
        var first = index, last = index
        while first > 0, index - first < 100, engine.rows(first - 1..<first).first?.wraps == true { first -= 1 }
        while last + 1 < engine.totalRows, last - index < 100, engine.rows(last..<last + 1).first?.wraps == true { last += 1 }
        var characters: [Character] = [], places: [ScreenPosition] = []
        for (offset, row) in engine.rows(first..<last + 1).enumerated() {
            for (column, cell) in row.cells.enumerated() where !cell.isWideTail {
                for character in cell.text.isEmpty ? " " : cell.text {
                    characters.append(character)
                    places.append(ScreenPosition(row: first + offset, column: column))
                }
            }
        }
        return (first..<last + 1, characters, places)
    }

    private func isCommandLine(_ row: ScreenRow) -> Bool {
        row.cells.contains { $0.content == .prompt } && row.cells.contains { $0.content == .input && !$0.text.isEmpty && $0.text != " " }
    }

    /// Where the command line starts whose output the review cursor is in, or that it is on; nil without marks.
    private var commandRow: Int? {
        var index = position.row
        while index >= 0 {
            let start = max(0, index - 499), rows = engine.rows(start..<index + 1)
            if let hit = rows.lastIndex(where: isCommandLine) { return start + hit }
            index = start - 1
        }
        return nil
    }

    private func typed(_ row: Int) -> String {
        engine.rows(row..<row + 1).first.map { row in
            row.cells.firstIndex { $0.content == .input }.map { row.text(from: $0).trimmingCharacters(in: .whitespaces) } ?? ""
        } ?? ""
    }

    /// Which of `commands` (oldest first) the review cursor is at. The screen can hold lines that were
    /// typed and given up, and lose old ones to `clear`, so both are matched from the end.
    public func indexOfCommand(in commands: [String]) -> Int? {
        guard let target = commandRow else { return nil }
        var index = commands.count - 1, bottom = engine.cursor.row
        while bottom >= target, index >= 0 {
            let start = max(target, bottom - 499)
            for (offset, row) in engine.rows(start..<bottom + 1).enumerated().reversed() where isCommandLine(row) {
                let text = typed(start + offset)
                let isSame = index >= 0 && (commands[index].hasPrefix(text) || text.hasPrefix(commands[index]))
                if start + offset == target { return isSame ? index : nil }
                if isSame { index -= 1 }
            }
            bottom = start - 1
        }
        return nil
    }

    /// The lines above, up to the command, that end in a colon, the nearest first.
    public var headersAbove: [String] {
        let here = position.row, first = max(commandRow ?? 0, here - 5000)
        return engine.rows(first..<here).reversed().filter { !$0.cells.contains { $0.content == .prompt } }.map(\.trimmedText).filter { $0.hasSuffix(":") }
    }

    /// What the review cursor is on, if anything, and all there is in its line. `command` is the one
    /// the line belongs to.
    public func actions(_ finder: ActionFinder, command: String?) -> (here: FoundAction?, all: [FoundAction]) {
        let line = wholeLine(position.row)
        let links = LinkFinder.links(in: engine, rows: line.rows, folder: nil)
        var all = finder.all(line.characters, line.places, links: links)
        let here = position
        var hit = all.last { action in
            guard let start = line.places.firstIndex(of: action.position), let at = line.places.lastIndex(where: { $0 <= here }) else { return false }
            return (start..<start + action.text.count).contains(at)
        }
        if let first = line.rows.first(where: { engine.rows($0..<$0 + 1).first.map(isCommandLine) == true }) {
            // Names in the prompt are only taken when the cursor is on them; the line itself is the command.
            let text = command ?? typed(first)
            // The line that is still being typed was not run.
            guard first != engine.cursor.row, !text.isEmpty else { return (hit, hit.map { [$0] } ?? []) }
            let action = FoundAction(text: text, target: .command(text), position: ScreenPosition(row: first, column: 0))
            all = [action] + all
            hit = hit ?? action
        }
        return (hit, all)
    }
}
