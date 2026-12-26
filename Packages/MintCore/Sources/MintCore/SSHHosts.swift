import Foundation

/// A host named in ~/.ssh/config, or saved in Basil.
public struct SSHHost: Equatable, Sendable {
    public var name: String
    public var hostName: String?
    public var user: String?
    public var port: Int?
    /// The command that connects.
    public var arguments: [String]
    public var isFromBasil = false

    init(name: String, hostName: String? = nil, user: String? = nil, port: Int? = nil, arguments: [String]? = nil, isFromBasil: Bool = false) {
        self.name = name
        self.hostName = hostName
        self.user = user
        self.port = port
        // The name is enough: ssh reads the rest itself.
        self.arguments = arguments ?? ["ssh", name]
        self.isFromBasil = isFromBasil
    }

    /// "web, admin at 10.0.0.1, port 2222"
    public var title: String {
        var address = [user, hostName].compactMap { $0 }.joined(separator: " at ")
        if hostName == nil, let user { address = "as \(user)" }
        return ([name, address] + (port.map { ["port \($0)"] } ?? []) + (isFromBasil ? ["from Basil"] : [])).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Reads the hosts of ssh's configuration, for a list. ssh itself reads the file when it connects,
/// so only names matter here; the rest is shown. Include is followed, Match blocks are skipped.
public enum SSHHosts {
    public static func user(home: URL) -> [SSHHost] {
        let folder = home.appendingPathComponent(".ssh", isDirectory: true)
        guard let text = try? String(contentsOf: folder.appendingPathComponent("config"), encoding: .utf8) else { return [] }
        return read(text, home: home)
    }

    public static func read(_ text: String, home: URL) -> [SSHHost] {
        var hosts: [SSHHost] = [], current: [Int] = []
        read(text, home, 0, &hosts, &current)
        return hosts
    }

    private static func read(_ text: String, _ home: URL, _ depth: Int, _ hosts: inout [SSHHost], _ current: inout [Int]) {
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let end = line.firstIndex(where: { " \t=".contains($0) }) else { continue }
            let value = line[end...].trimmingCharacters(in: CharacterSet(charactersIn: " \t=\""))
            func setFirst<T>(_ path: WritableKeyPath<SSHHost, T?>, _ new: T?) {
                for index in current where hosts[index][keyPath: path] == nil { hosts[index][keyPath: path] = new }
            }
            switch line[..<end].lowercased() {
            case "host":
                current = []
                for word in value.split(whereSeparator: { " \t\"".contains($0) }).map(String.init) where !word.contains(where: { "*?!".contains($0) }) {
                    if let index = hosts.firstIndex(where: { $0.name == word }) { current.append(index) } else if isSafe(word) {
                        current.append(hosts.count)
                        hosts.append(SSHHost(name: word))
                    }
                }
            case "match": current = []
            case "hostname": setFirst(\.hostName, value)
            case "user": setFirst(\.user, value)
            case "port": setFirst(\.port, Int(value))
            case "include" where depth < 8:
                for file in value.split(whereSeparator: { " \t\"".contains($0) }).flatMap({ files(String($0), home) }) {
                    guard let included = try? String(contentsOf: file, encoding: .utf8) else { continue }
                    // An included file does not change which host the lines after Include are about.
                    var inner = current
                    read(included, home, depth + 1, &hosts, &inner)
                }
            default: break
            }
        }
    }

    private static func files(_ pattern: String, _ home: URL) -> [URL] {
        let url = pattern.hasPrefix("~/") ? home.appendingPathComponent(String(pattern.dropFirst(2)))
            : pattern.hasPrefix("/") ? URL(fileURLWithPath: pattern) : home.appendingPathComponent(".ssh/" + pattern)
        guard url.lastPathComponent.contains(where: { "*?".contains($0) }) else { return [url] }
        let folder = url.deletingLastPathComponent()
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { fnmatch(url.lastPathComponent, $0, FNM_PERIOD) == 0 }.sorted().map(folder.appendingPathComponent)
    }

    /// What starts with a dash would be an option of ssh, and some options run programs.
    static func isSafe(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && !name.unicodeScalars.contains { $0.properties.generalCategory == .control || $0 == " " }
    }

    /// Whether a command line is ssh with a server's name last, and so no command for the server.
    public static func isLogin(_ command: String) -> Bool {
        // Quoted and escaped spaces belong to a word.
        let words = command.matches(of: /(?:'[^']*'|\\.|[^\s'\\])+/).map(\.output)
        guard words.count > 1, words[0] == "ssh", let last = words.last, !last.hasPrefix("-") else { return false }
        // Options before the name may have a value; anything else before it is the name.
        return !words.dropFirst().dropLast().enumerated().contains { index, word in !word.hasPrefix("-") && !words[index].hasPrefix("-") }
    }

    /// The arguments of ssh for "host", "user@host" or "user@host:port"; nil for anything else.
    public static func arguments(_ text: String) -> [String]? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard isSafe(text), !text.contains(where: \.isWhitespace) else { return nil }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        // More colons are an IPv6 address.
        guard parts.count == 2 else { return ["ssh", text] }
        guard let port = UInt16(parts[1]), port > 0, !parts[0].isEmpty else { return nil }
        return ["ssh", "-p", String(port), String(parts[0])]
    }
}
