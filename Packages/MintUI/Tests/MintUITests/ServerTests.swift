import Foundation
import MintCore
import MintReader
import MintTerminal
@testable import MintUI
import Testing

/// An sshd of the test's own on this Mac, with new keys, an empty home folder and the given shell.
/// Nothing of the user's is read: ssh gets its configuration with -F.
private final class TestServer: @unchecked Sendable {
    let folder: URL
    private let process = Process()
    var config: String { folder.appendingPathComponent("config").path }
    var temporary: URL { folder.appendingPathComponent("temporary") }
    var home: URL { folder.appendingPathComponent("home") }

    /// Away from the main thread, where other tests measure time.
    static func start(shell: String, options: String = "") async throws -> TestServer {
        try await Task.detached { try TestServer(shell: shell, options: options) }.value
    }

    private init(shell: String, options: String) throws {
        // Short, without spaces: sshd reads the paths from its configuration.
        folder = URL(fileURLWithPath: "/tmp/mint-sshd-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("home"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        for name in ["host", "key"] { try Self.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", folder.appendingPathComponent(name).path]) }
        let port = Int.random(in: 42000...59000), path = folder.path
        try """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(path)/host
        AuthorizedKeysFile \(path)/key.pub
        PidFile none
        StrictModes no
        UsePAM no
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        SetEnv HOME=\(path)/home SHELL=\(shell) TMPDIR=\(path)/temporary TMUX_TMPDIR=\(path)/temporary
        """.write(toFile: path + "/sshd_config", atomically: true, encoding: .utf8)
        try """
        Host web
          HostName 127.0.0.1
          Port \(port)
          IdentityFile \(path)/key
          IdentitiesOnly yes
          IdentityAgent none
          UserKnownHostsFile /dev/null
          StrictHostKeyChecking no
          LogLevel ERROR
          \(options)
        """.write(toFile: config, atomically: true, encoding: .utf8)
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
        process.arguments = ["-D", "-f", path + "/sshd_config"]
        process.standardError = FileHandle.nullDevice
        try process.run()
        usleep(300_000)
    }

    func stop() {
        // A test that failed can leave tmux running.
        let socket = temporary.appendingPathComponent("tmux-\(getuid())/default").path
        if let tmuxPath, FileManager.default.fileExists(atPath: socket) { try? Self.run(tmuxPath, ["-S", socket, "kill-server"]) }
        process.terminate()
        // Shells that are just ending may still write there.
        for _ in 0..<10 where FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.removeItem(at: folder)
            usleep(100_000)
        }
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
    }
}

@MainActor
@Suite(.serialized)
struct ServerTests {
    nonisolated static let shells = ["/bin/zsh", "/bin/bash", "/opt/homebrew/bin/fish"].filter(FileManager.default.isExecutableFile)

    @Test(arguments: shells) func commandsOnAServerAreToldApart(_ shell: String) async throws {
        let server = try await TestServer.start(shell: shell)
        defer { server.stop() }
        try "export MINE=profile; PS1='srv> '\n".write(to: server.home.appendingPathComponent(shell.hasSuffix("zsh") ? ".zshrc" : ".bash_profile"), atomically: true, encoding: .utf8)
        try await LiveSession.run { live in
            let session = live.session
            session.type("ssh -F \(server.config) web")
            let name = (shell as NSString).lastPathComponent
            try await live.wait("ready on the server", seconds: 15) { session.isAtServerPrompt }
            #expect(session.currentShell == name)
            // Only the server's own prompt takes a command.
            #expect(session.run("echo \"$MINE-$HOME\"; false") == nil)
            try await live.wait("the status on the server") { session.history.last?.status == 1 }
            #expect(session.history.last?.command == "echo \"$MINE-$HOME\"; false")
            // The user's own files on the server were read, and Mint says the status in words or in Fish's prompt.
            if name != "fish" { try await live.wait("the output") { live.said.contains { $0.contains("profile") && $0.contains("sshd") } } }
            try await live.wait("the status in words") { live.said.contains("Exit status 1") || live.said.last?.contains("left bracket 1") == true }
            // Mint's scripts are gone from the server.
            #expect(try FileManager.default.contentsOfDirectory(atPath: server.temporary.path).isEmpty)
            try await live.wait("the next prompt") { session.isAtServerPrompt }
            #expect(session.run("env | grep -c MINT_; true") == nil)
            try await live.wait("the second command") { session.history.count == 2 && session.history.last?.status == 0 }
            try await live.wait("no variables of Mint") { live.said.contains("0") }
            #expect(!live.said.contains("blank"), "\(live.said)")
            try await live.wait("the last prompt") { session.isAtServerPrompt }
            #expect(session.run("exit 7") == nil)
            try await live.wait("the end of the connection") { session.lastCommand?.command.hasPrefix("ssh ") == true }
            #expect(session.lastCommand?.status == 7)
            // In the order of the screen. Fish tells the end of "exit" too.
            #expect(session.history.first?.command.hasPrefix("ssh ") == true && [3, 4].contains(session.history.count), "\(session.history)")
            #expect(session.currentShell == "zsh" && !session.isAtServerPrompt)
        }
    }

    /// The server is asked whether the echo is off; the words count only where it cannot be asked.
    @Test(arguments: shells) func passwordsOnAServer(_ shell: String) async throws {
        let server = try await TestServer.start(shell: shell)
        defer { server.stop() }
        try "#!/bin/sh\nstty $1; printf '%s: ' \"$2\"; [ -z \"$3\" ] || { sleep 0.2; stty $3; }; read x; stty echo; echo; echo got ${#x}\n".write(to: server.home.appendingPathComponent("ask"), atomically: true, encoding: .utf8)
        try await LiveSession.run { live in
            let session = live.session
            session.type("ssh -F \(server.config) web")
            try await live.wait("the server", seconds: 15) { session.isAtServerPrompt }
            #expect(session.run("sh ~/ask -echo Number") == nil)
            try await live.wait("a password prompt") { session.isReadingPassword }
            session.send(TerminalKey(code: TerminalKey.code(macKeyCode: 0), text: "a", unshifted: "a"), kind: .character)
            #expect(live.said.last == "star")
            session.type("bc")
            #expect(!session.isReadingPassword)
            try await live.wait("the answer") { live.said.contains("got 3") }
            try await live.wait("the prompt") { session.isAtServerPrompt }
            // The echo goes off only after the question.
            #expect(session.run("sh ~/ask echo Code -echo") == nil)
            try await live.wait("a late password prompt") { session.isReadingPassword }
            session.type("abcde")
            try await live.wait("the late answer") { live.said.contains("got 5") }
            try await live.wait("the prompt after it") { session.isAtServerPrompt }
            #expect(session.run("sh ~/ask echo Password") == nil)
            try await live.wait("the question") { live.said.contains { $0.hasPrefix("Password") } }
            try await live.wait("no password prompt") { !session.isReadingPassword }
            session.type("x")
            try await live.wait("the prompt again") { session.isAtServerPrompt }
            session.type("exit")
            try await live.wait("the end of the connection") { session.lastCommand?.command.hasPrefix("ssh ") == true }
            // A command over ssh, which leaves no way to ask.
            session.type("ssh -F \(server.config) -t web 'sh ~/ask -echo Password'")
            try await live.wait("a password prompt by its words") { session.isReadingPassword }
            session.type("abcd")
            try await live.wait("its answer") { live.said.contains("got 4") }
            #expect(!session.isReadingPassword)
        }
    }

    /// Asked at the server's prompt; one is opened by its number, whatever its name.
    @Test(.enabled(if: tmuxPath != nil), arguments: shells) func tmuxSessionsOfAServer(_ shell: String) async throws {
        TerminalWindowController.showsWindows = false
        let server = try await TestServer.start(shell: shell)
        try await LiveSession.run { live in
            var tabs: [TerminalWindowController] = []
            live.window.adoptTab = { new, _ in
                tabs.append(new)
                new.onClose = { closed in tabs.removeAll { $0 === closed } }
            }
            let session = live.session
            defer { server.stop() }
            session.type("ssh -F \(server.config) web")
            try await live.wait("the server", seconds: 15) { session.isAtServerPrompt }
            let place = try #require(live.window.tmuxPlace().place)
            #expect(await place.sessions() == .sessions([]))
            #expect(session.run("\(tmuxPath!) -f /dev/null new-session -d -s 'it; is'; \(tmuxPath!) new-session -d -s two; echo made") == nil)
            try await live.wait("two sessions") { live.said.contains("made") }
            try await live.wait("the prompt") { session.isAtServerPrompt }
            guard case .sessions(let all) = await place.sessions() else {
                Issue.record("tmux was not asked")
                return
            }
            #expect(all.map { $0.title(isHere: false) } == ["it; is, 1 window", "two, 1 window"])
            #expect(await place.end(all[1].id))
            #expect(session.run("export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin; echo path") == nil)
            try await live.wait("the prompt again") { live.said.contains("path") && session.isAtServerPrompt }
            live.window.openTmuxSession(all[0].id, at: place)
            try await live.wait("its tab", seconds: 15) { tabs.count == 1 && live.said.contains("tmux session it; is, 1 tab") }
            #expect(await place.end(all[0].id))
            try await live.wait("the end") { tabs.isEmpty && session.tmux == nil }
        }
    }

    /// tmux on a server, whose connection is lost: the tabs close, the shell here is back, and tmux goes on there.
    @Test(.enabled(if: tmuxPath != nil)) func tmuxWithALostConnection() async throws {
        TerminalWindowController.showsWindows = false
        let server = try await TestServer.start(shell: "/bin/zsh"), socket = "mint-test-\(UUID().uuidString.prefix(8))"
        func run(_ path: String, _ arguments: [String]) -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.environment = ["PATH": "/usr/bin:/bin", "TMUX_TMPDIR": server.temporary.path]
            process.standardOutput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return -1 }
            process.waitUntilExit()
            return process.terminationStatus
        }
        defer {
            _ = run(tmuxPath!, ["-L", socket, "kill-server"])
            server.stop()
        }
        try await LiveSession.run { live in
            var tabs: [TerminalWindowController] = []
            live.window.adoptTab = { new, _ in
                tabs.append(new)
                new.onClose = { closed in tabs.removeAll { $0 === closed } }
            }
            #expect(live.session.run("ssh -F \(server.config) -t web '\(tmuxPath!) -L \(socket) -f /dev/null -CC new-session -A -s work'") == nil)
            try await live.wait("the tab", seconds: 15) { tabs.first?.session.tmuxPane?.shell == "zsh" }
            tabs[0].session.isActive = true
            tabs[0].session.type("echo $((6*7))")
            try await live.wait("the output") { live.said.contains("42") }
            // tmux on the server knows about the echo, and nothing of the question shows in the pane.
            tabs[0].session.type("stty -echo; printf 'Number: '; read x; stty echo")
            try await live.wait("a password prompt in tmux") { tabs[0].session.isReadingPassword }
            tabs[0].session.type("a")
            tabs[0].session.type("printf 'Password: '; read x")
            try await live.wait("the question") { live.said.contains { $0.hasPrefix("Password") } }
            try await live.wait("no password prompt in tmux") { !tabs[0].session.isReadingPassword }
            #expect(!tabs[0].session.engine.isAlternateScreen && !live.said.contains { $0 == "yes" || $0 == "no" })
            tabs[0].session.type("b")
            // Files of this Mac are not those of the server.
            tabs[0].session.type("echo /etc/hosts https://example.com/x")
            try await live.wait("the names") { live.said.contains { $0.contains("example") && !$0.contains("echo") } }
            _ = tabs[0].session.review.moveLine(-1)
            try await live.wait("the way to ask the server") { tabs[0].session.serverChannel != nil }
            @MainActor func targets(_ session: TerminalSession) async throws -> [ActionTarget] {
                var found: [ActionTarget]?
                session.actionsAtReview { found = $0?.all.map(\.target) ?? [] }
                try await live.wait("the names here") { found != nil }
                return found ?? []
            }
            // Only the machine that tmux runs on is asked.
            let channel = try #require(tabs[0].session.serverChannel), me = Int(ProcessInfo.processInfo.processIdentifier)
            #expect(await !channel.runs(me, on: "elsewhere"))
            #expect(await !channel.runs(99_999_999, on: ProcessInfo.processInfo.hostName))
            let both = try await targets(tabs[0].session)
            #expect(both.contains(.address(URL(string: "https://example.com/x")!)) && both.contains(.serverFile(path: "/etc/hosts", line: nil)) && tabs[0].session.localFolder == nil, "\(both)")
            // Names count from the folder of the shell, which tmux knows when the shell does not tell.
            try FileManager.default.createDirectory(at: server.home.appendingPathComponent("work"), withIntermediateDirectories: true)
            try "x".write(to: server.home.appendingPathComponent("work/notes.txt"), atomically: true, encoding: .utf8)
            tabs[0].session.type("cd \(server.home.path)/work; echo see notes.txt")
            try await live.wait("the file's name") { live.said.contains { $0.hasPrefix("see notes") } }
            _ = tabs[0].session.review.moveLine(-1)
            let file = try await targets(tabs[0].session)
            #expect(file.contains { if case .serverFile(let path, _) = $0 { path.hasSuffix("/home/work/notes.txt") } else { false } }, "\(file)")
            #expect(tabs[0].session.links().allSatisfy { if case .address = $0.target { true } else { false } })
            #expect(run("/usr/bin/pkill", ["-KILL", "-f", "ssh .*-F \(server.config)"]) == 0)
            try await live.wait("the end") { tabs.isEmpty && live.session.tmux == nil }
            #expect(live.said.contains { $0.hasPrefix("tmux has ended") }, "\(live.said)")
            live.session.type("echo $((7*8))")
            try await live.wait("the shell here") { live.said.contains("56") }
            #expect(run(tmuxPath!, ["-L", socket, "has-session", "-t", "work"]) == 0)
        }
    }

    @Test(arguments: shells) func actionsOnAServer(_ shell: String) async throws {
        let server = try await TestServer.start(shell: shell)
        defer { server.stop() }
        let files = FileManager.default, work = server.home.appendingPathComponent("work")
        try files.createDirectory(at: work.appendingPathComponent("it's here/deep"), withIntermediateDirectories: true)
        try files.createDirectory(at: server.folder.appendingPathComponent("downloads"), withIntermediateDirectories: true)
        try "text on the server\n".write(to: work.appendingPathComponent("My Notes.txt"), atomically: true, encoding: .utf8)
        try "code".write(to: work.appendingPathComponent("a.c"), atomically: true, encoding: .utf8)
        try await LiveSession.run { live in
            let session = live.session
            @MainActor func find(_ command: String) async throws -> (here: FoundAction?, all: [FoundAction])? {
                try await live.wait("a prompt") { session.isAtServerPrompt }
                let count = session.history.count
                #expect(session.run(command) == nil)
                try await live.wait("the end of \(command)") { session.history.count == count + 1 && session.isAtServerPrompt }
                session.review.reset()
                _ = session.review.moveCommand(-1)
                _ = session.review.moveLine(1)
                var answer: (here: FoundAction?, all: [FoundAction])??
                session.actionsAtReview { answer = .some($0) }
                try await live.wait("an answer") { answer != nil }
                return answer!
            }
            session.type("ssh -F \(server.config) web")
            try await live.wait("the server", seconds: 15) { session.isAtServerPrompt }
            let path = work.path
            _ = try await find("cd ~/work")
            #expect(try await find("echo My Notes.txt a.c:12: bad nothing")?.all.map(\.target) ==
                [.serverFile(path: path + "/My Notes.txt", line: nil), .serverFile(path: path + "/a.c", line: 12)])
            // Names in the folder the command was about, the home folder, and one with a quote in it.
            #expect(try await find("ls \"it's here\"")?.here?.target == .serverFolder(path + "/it's here/deep"))
            #expect(try await find("echo '~/work'")?.here?.target == .serverFolder(path))

            // Copies, with the mark of a download.
            #expect(ServerFiles.save(path + "/My Notes.txt", live.window, to: server.folder.appendingPathComponent("downloads")) == "Copying My Notes.txt")
            try await live.wait("the copy") { live.said.contains("My Notes.txt is in downloads") }
            _ = ServerFiles.save(path + "/My Notes.txt", live.window, to: server.folder.appendingPathComponent("downloads"))
            try await live.wait("the second copy") { live.said.contains("My Notes 2.txt is in downloads") }
            let copy = server.folder.appendingPathComponent("downloads/My Notes.txt")
            #expect(try String(contentsOf: copy, encoding: .utf8) == "text on the server\n")
            #expect(try copy.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
            _ = ServerFiles.save(path + "/none", live.window, to: server.folder.appendingPathComponent("downloads"))
            try await live.wait("the failure") { live.said.contains("none could not be copied") }
            #expect(try files.contentsOfDirectory(atPath: server.folder.appendingPathComponent("downloads").path).count == 2)

            var opened: [URL] = []
            let opener = LinkOpener.opener
            LinkOpener.opener = { opened.append($0); return true }
            defer { LinkOpener.opener = opener }
            _ = ServerFiles.open(path + "/a.c", line: nil, live.window)
            try await live.wait("the open copy") { live.said.contains("Opening a copy") }
            #expect(opened.first?.lastPathComponent == "a.c")

            // The key goes to a folder.
            _ = try await find("ls 'it'\\''s here'")
            live.window.act()
            try await live.wait("going there") { live.said.contains("Going to deep") }
            try await live.wait("the end of cd") { session.history.last?.command.hasPrefix("cd ") == true && session.isAtServerPrompt }

            // After the connection nothing of the server is looked up, neither there nor on this Mac.
            try await live.wait("the last prompt") { session.isAtServerPrompt }
            _ = try await find("echo /etc")
            session.type("exit")
            try await live.wait("the end of the connection") { session.lastCommand?.command.hasPrefix("ssh ") == true }
            var last: (here: FoundAction?, all: [FoundAction])??
            session.actionsAtReview { last = .some($0) }
            #expect(last??.all.isEmpty == true, "\(String(describing: last))")
        }
    }

    @Test func otherUsesOfSshStayAsTheyAre() async throws {
        let server = try await TestServer.start(shell: "/bin/zsh")
        defer { server.stop() }
        try await LiveSession.run { live in
            for command in ["ssh -F \(server.config) web echo plain-$((1+1))", "ssh -F \(server.config) -o LogLevel=ERROR web 'echo two; exit 4'",
                            "echo in | ssh -F \(server.config) web cat"] {
                live.session.type(command)
                let count = live.session.history.count
                try await live.wait("the end of \(command)") { live.session.history.count == count + 1 }
            }
            #expect(live.session.history.map(\.status) == [0, 4, 0])
            try await live.wait("the output") { live.said.contains("plain dash 2") && live.said.contains("two") && live.said.contains("in") }
        }
    }

    @Test func configuredCommandsStay() async throws {
        let server = try await TestServer.start(shell: "/bin/zsh", options: "RemoteCommand echo configured\n  RequestTTY yes")
        defer { server.stop() }
        try await LiveSession.run { live in
            live.session.type("ssh -F \(server.config) web")
            try await live.wait("the end") { live.session.history.last?.status == 0 }
            try await live.wait("the output") { live.said.contains("configured") }
        }
    }
}
