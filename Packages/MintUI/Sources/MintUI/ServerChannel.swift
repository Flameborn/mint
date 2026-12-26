import Foundation
import MintReader
import MintTerminal

/// Asks the server of a running ssh, over that same connection: no new login, no password. The
/// socket was made by `mint-ssh`.
@MainActor
final class ServerChannel {
    /// The ssh that has the connection.
    let process: pid_t
    private let socket: String
    private(set) var home = ""
    /// What is known of the server's disk while one question is answered.
    private var known: [String: Bool?] = [:]

    init?(process: pid_t, folder: URL) {
        self.process = process
        socket = folder.appendingPathComponent(String(process)).path
        guard FileManager.default.fileExists(atPath: socket) else { return nil }
    }

    /// Goes through `find` until every path it asked for is known; nil when the server did not answer.
    func resolve<T>(_ find: (_ home: String, _ isFolder: @escaping (String) -> Bool?) -> T) async -> T? {
        known = [:]
        if home.isEmpty {
            guard await ask([]) else { return nil }
        }
        // What is found leads to more questions, such as names in a folder of the command.
        for _ in 0..<5 {
            let missing = Missing(), known = known
            let result = find(home) { path in
                if let answer = known[path] { return answer }
                missing.paths.insert(path)
                return nil
            }
            if missing.paths.isEmpty { return result }
            guard await ask(Array(missing.paths.prefix(20_000))) else { return nil }
        }
        return nil
    }

    private final class Missing { var paths: Set<String> = [] }

    private func ask(_ paths: [String]) async -> Bool {
        // Names come from the screen. Quoted they are only names, and a line end cannot be in one.
        let paths = paths.filter { !$0.contains(where: \.isNewline) && !$0.contains("\0") }
        let script = "printf '%s\\n' \"$HOME\"\nt() { if [ -d \"$1\" ]; then echo d; elif [ -e \"$1\" ]; then echo f; else echo n; fi; }\n"
            + paths.map { "t \(Self.quoted($0))\n" }.joined()
        guard let answer = await Self.run(arguments(["sh"]), input: Data(script.utf8), seconds: 5), answer.status == 0 else { return false }
        let lines = String(decoding: answer.output, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > paths.count, lines[0].hasPrefix("/") else { return false }
        home = String(lines[0])
        for (path, line) in zip(paths, lines.dropFirst()) { known.updateValue(line == "d" ? true : line == "f" ? false : nil, forKey: path) }
        return true
    }

    /// How a program in that terminal of the server takes what is typed.
    func inputMode(of terminal: String) async -> InputMode? {
        guard InputMode.isTerminal(terminal), let answer = await Self.run(arguments(["sh"]), input: Data((InputMode.script(terminal) + "\n").utf8), seconds: 5) else { return nil }
        return InputMode(rawValue: String(decoding: answer.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func size(of path: String) async -> Int? {
        guard let answer = await Self.run(arguments(["sh"]), input: Data("wc -c < \(Self.quoted(path))\n".utf8), seconds: 5), answer.status == 0 else { return nil }
        return Int(String(decoding: answer.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Copies a file from the server. The copy is marked as downloaded, so macOS checks it like one from the web.
    func copy(_ path: String, to file: URL) async -> Bool {
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let handle = try? FileHandle(forWritingTo: file) else { return false }
        let answer = await Self.run(arguments(["sh"]), input: Data("cat < \(Self.quoted(path))\n".utf8), into: handle, seconds: 3600)
        guard answer?.status == 0 else {
            try? FileManager.default.removeItem(at: file)
            return false
        }
        var file = file, values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Mint", kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
        try? file.setResourceValues(values)
        return true
    }

    /// Whether a process of this user runs there under that number, on a machine of that name.
    func runs(_ process: Int, on host: String) async -> Bool {
        guard let answer = await Self.run(arguments(["sh"]), input: Data("kill -0 \(process) && uname -n\n".utf8), seconds: 5), answer.status == 0 else { return false }
        return String(decoding: answer.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == host
    }

    /// Runs a script for sh as the login shell there, because only then it knows where programs are.
    func runAtLogin(_ script: String) async -> String? {
        let line = "exec \"${SHELL:-/bin/sh}\" -lc " + Self.quoted("exec sh -c " + Self.quoted(script)) + "\n"
        return await Self.run(arguments(["sh"]), input: Data(line.utf8), seconds: 10).map { String(decoding: $0.output, as: UTF8.self) }
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Without the socket ssh would connect by itself; the last options make that fail at once.
    private func arguments(_ command: [String]) -> [String] {
        ["-F", "/dev/null", "-S", socket, "-o", "ControlMaster=no", "-o", "BatchMode=yes", "-o", "ProxyCommand=/usr/bin/false", "-T", "server"] + command
    }

    nonisolated static func run(_ arguments: [String], program: String = "/usr/bin/ssh", environment: [String: String]? = nil, input: Data, into file: FileHandle? = nil, seconds: Double) async -> (status: Int32, output: Data)? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), stdin = Pipe(), stdout = Pipe()
                process.executableURL = URL(fileURLWithPath: program)
                if let environment { process.environment = environment }
                process.arguments = arguments
                process.standardInput = stdin
                process.standardOutput = file ?? stdout
                process.standardError = FileHandle.nullDevice
                do { try process.run() } catch { return done.resume(returning: nil) }
                let end = DispatchWorkItem { process.terminate() }
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: end)
                // On a thread of its own: a long list fills the pipe while answers fill the other.
                DispatchQueue.global().async {
                    // ssh can be gone already; writing would then end Mint.
                    _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                    try? stdin.fileHandleForWriting.write(contentsOf: input)
                    try? stdin.fileHandleForWriting.close()
                }
                let output = file == nil ? (try? stdout.fileHandleForReading.readToEnd()) ?? Data() : Data()
                process.waitUntilExit()
                end.cancel()
                try? file?.close()
                done.resume(returning: (process.terminationStatus, output))
            }
        }
    }
}
