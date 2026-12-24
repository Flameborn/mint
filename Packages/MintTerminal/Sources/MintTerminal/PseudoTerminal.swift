import CPseudoTerminal
import Darwin
import Foundation

/// A shell or program running on its own pseudo-terminal.
public final class PseudoTerminal: @unchecked Sendable {
    public struct Failure: Error, LocalizedError {
        public let step: String
        public let code: Int32
        public var errorDescription: String? { "\(step): \(String(cString: strerror(code)))" }
    }

    public let processID: pid_t
    private let descriptor: Int32
    private let writes = DispatchQueue(label: "com.flameborn.mint.pty-write", qos: .userInteractive)

    /// Starts `executable`. Its output waits until `startReading`.
    public init(executable: String, arguments: [String], environment: [String: String], folder: String,
                columns: Int, rows: Int) throws {
        let master = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC)
        guard master >= 0 else { throw Failure(step: "No pseudo-terminal", code: errno) }
        var name = [CChar](repeating: 0, count: 128)
        guard grantpt(master) == 0, unlockpt(master) == 0, ptsname_r(master, &name, name.count) == 0 else {
            let code = errno
            close(master)
            throw Failure(step: "No pseudo-terminal", code: code)
        }
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)

        let slave = open(name, O_RDWR | O_NOCTTY | O_CLOEXEC)
        guard slave >= 0 else {
            let code = errno
            close(master)
            throw Failure(step: "No pseudo-terminal", code: code)
        }
        _ = ioctl(slave, TIOCSWINSZ, &size)
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let code = mint_spawn(&pid, slave, executable, &argv, &envp, folder)
        close(slave)
        guard code == 0 else {
            close(master)
            throw Failure(step: "\(executable) did not start", code: code)
        }
        processID = pid
        descriptor = master
    }

    /// `onOutput` and then `onExit` run on the reader thread; output is read again only after
    /// `onOutput` returns, so a program that prints fast is slowed down instead of filling memory.
    /// `onExit` gets the exit status, or 128 plus the signal, like shells count it. Call once.
    public func startReading(onOutput: @escaping @Sendable (UnsafeRawBufferPointer) -> Void,
                             onExit: @escaping @Sendable (Int) -> Void) {
        let thread = Thread { [self] in
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 16, alignment: 16)
            defer { buffer.deallocate() }
            while true {
                let count = read(descriptor, buffer.baseAddress, buffer.count)
                if count > 0 {
                    onOutput(UnsafeRawBufferPointer(rebasing: buffer[..<count]))
                } else if count == 0 || errno != EINTR {
                    break
                }
            }
            var status: Int32 = 0
            while waitpid(processID, &status, 0) < 0, errno == EINTR {}
            let signal = status & 0x7F
            onExit(signal == 0 ? Int((status >> 8) & 0xFF) : 128 + Int(signal))
        }
        thread.name = "Mint terminal reader"
        thread.qualityOfService = .userInteractive
        thread.stackSize = 1 << 21
        thread.start()
    }

    deinit {
        // Pending writes hold a reference, so none can use the descriptor after this.
        close(descriptor)
    }

    public func write(_ data: Data) {
        guard !data.isEmpty else { return }
        writes.async { [self] in
            data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let count = Darwin.write(descriptor, bytes.baseAddress! + offset, bytes.count - offset)
                    if count > 0 { offset += count } else if errno != EINTR { return }
                }
            }
        }
    }

    public func resize(columns: Int, rows: Int, width: Int, height: Int) {
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns),
                           ws_xpixel: UInt16(clamping: width), ws_ypixel: UInt16(clamping: height))
        _ = ioctl(descriptor, TIOCSWINSZ, &size)
    }

    /// Whether what is typed is not shown: a password prompt. Line editors such as Fish's turn the
    /// echo off too, but they also leave line mode, which password prompts do not.
    public var isReadingPassword: Bool {
        var state = termios()
        guard tcgetattr(descriptor, &state) == 0 else { return false }
        return state.c_lflag & tcflag_t(ECHO) == 0 && state.c_lflag & tcflag_t(ICANON) != 0
    }

    /// The program in the foreground, when it is not the shell itself.
    /// The number of the process that leads the program in front; nil when that is the shell.
    public var foregroundProcess: pid_t? {
        let group = tcgetpgrp(descriptor)
        return group > 0 && group != processID ? group : nil
    }

    public var foregroundProgram: String? {
        guard let group = foregroundProcess else { return nil }
        var name = [CChar](repeating: 0, count: 256)
        return proc_name(group, &name, UInt32(name.count)) > 0 ? String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) : nil
    }

    /// Tells the shell and its programs that the terminal is gone, like closing a window does.
    public func hangUp() {
        let group = tcgetpgrp(descriptor)
        if group > 0, group != processID { killpg(group, SIGHUP) }
        killpg(processID, SIGHUP)
    }
}
