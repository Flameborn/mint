import Foundation
import MintCore
import MintTerminal
import Synchronization
import Testing

/// Runs real shells with an empty home folder, never the user's files.
final class ShellRun: Sendable {
    let engine = TerminalEngine(columns: 80, rows: 24, scrollbackLines: 1000, version: "Mint test")
    let home: URL
    private let state = Mutex((events: [TerminalEvent](), status: Int?.none, raw: Data()))
    private let pty = Mutex<PseudoTerminal?>(nil)

    init(_ shell: String, files: [String: String] = [:]) throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("mint-test-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        for (name, text) in files {
            let url = home.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let launch = ShellLaunch(shell: shell, folder: home.path, version: "0",
                                 base: ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "USER": NSUserName()])
        let started = try PseudoTerminal(executable: launch.executable, arguments: launch.arguments, environment: launch.environment,
                                         folder: launch.folder, columns: 80, rows: 24)
        pty.withLock { $0 = started }
        started.startReading(onOutput: { [self] bytes in
            let (events, reply) = engine.process(bytes)
            state.withLock {
                $0.events += events
                $0.raw.append(contentsOf: bytes)
            }
            pty.withLock { $0 }?.write(reply)
        }, onExit: { [self] status in state.withLock { $0.status = status } })
    }

    var events: [TerminalEvent] { state.withLock { $0.events } }
    var status: Int? { state.withLock { $0.status } }
    var raw: String { String(decoding: state.withLock { $0.raw }, as: UTF8.self) }
    var screen: String { engine.snapshot().rows.map(\.trimmedText).joined(separator: "\n").trimmingCharacters(in: .newlines) }
    func type(_ text: String) { pty.withLock { $0 }?.write(Data(text.utf8)) }

    func wait(_ what: String, _ seconds: Double = 10, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end {
                Issue.record("Timed out waiting for \(what). Screen:\n\(screen)\nEvents: \(events)")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func stop() async throws {
        type("\u{15}exit\r")
        try? await wait("exit") { self.status != nil }
        pty.withLock { $0 }?.hangUp()
        pty.withLock { $0 = nil }
        try? FileManager.default.removeItem(at: home)
    }
}

struct ShellTests {
    static let shells = ["/opt/homebrew/bin/fish", "/bin/zsh", "/bin/bash"].filter(FileManager.default.isExecutableFile)

    @Test(arguments: shells) func reportsPromptsStatusesAndFolders(_ shell: String) async throws {
        let run = try ShellRun(shell)
        try await run.wait("the first prompt") { run.events.contains(.inputStarted) }
        run.type("false\r")
        try await run.wait("status 1") { run.events.contains(.commandEnded(status: 1)) }
        run.type("mkdir 'a b'; cd 'a b'\r")
        try await run.wait("the folder") { run.events.contains { if case .folderChanged(let f) = $0 { f.hasSuffix("/a%20b") } else { false } } }
        run.type("echo \u{e9} | cat; true\r")
        try await run.wait("the command") { run.events.contains(.commandStarted("echo \u{e9} | cat; true")) }
        // A controlling terminal: job control works and /dev/tty opens.
        run.type("echo ok > /dev/tty; tty\r")
        try await run.wait("the terminal") { run.screen.contains("\nok\n/dev/ttys") }
        #expect(!run.screen.contains("no job control"))
        try await run.stop()
        #expect(run.status == 0)
    }

    @Test func listsRegisteredShells() {
        #expect(ShellLaunch.registeredShells.contains("/bin/zsh"))
        #expect(ShellLaunch.registeredShells.allSatisfy { $0.hasPrefix("/") })
    }

    @Test func zshAndBashReadTheUsersFiles() async throws {
        let zsh = try ShellRun("/bin/zsh", files: [".zshenv": "A=env", ".zprofile": "B=profile", ".zshrc": "C=rc; PS1='mine> '"])
        try await zsh.wait("zsh's prompt") { zsh.screen.contains("mine>") }
        zsh.type("echo $A-$B-$C-${ZDOTDIR-none}\r")
        try await zsh.wait("zsh's files") { zsh.screen.contains("env-profile-rc-none") }
        try await zsh.stop()
        let bash = try ShellRun("/bin/bash", files: [".bash_profile": "A=profile; PS1='mine> '; PROMPT_COMMAND='B=hook'"])
        try await bash.wait("bash's prompt") { bash.screen.contains("mine>") }
        bash.type("echo $A-$B\r")
        try await bash.wait("bash's files") { bash.screen.contains("profile-hook") }
        try await bash.stop()
    }
}
