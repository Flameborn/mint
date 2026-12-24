import Foundation
import MintCore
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
        SetEnv HOME=\(path)/home SHELL=\(shell) TMPDIR=\(path)/temporary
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
        process.terminate()
        try? FileManager.default.removeItem(at: folder)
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
            try await live.wait("the end of the connection") { session.history.last?.command.hasPrefix("ssh ") == true }
            #expect(session.history.last?.status == 7)
            // Fish tells the end of "exit" too.
            #expect(session.history.dropLast().map(\.command).dropFirst(2).allSatisfy { $0 == "exit 7" }, "\(session.history)")
            #expect(session.currentShell == "zsh" && !session.isAtServerPrompt)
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
