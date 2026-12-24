import Darwin
import Foundation

/// How a shell is started: as a login shell, with what it needs to tell Mint about prompts,
/// commands and exit statuses (OSC 133) and the current folder (OSC 7). Fish does that by itself;
/// zsh and bash get small scripts from the app that load the user's own files first.
public struct ShellLaunch: Sendable, Equatable {
    public var executable: String
    public var arguments: [String]
    public var environment: [String: String]
    public var folder: String

    /// The login shell from the user database (SHELL can be stale or missing in an app).
    public static var loginShell: String {
        var entry = passwd(), result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 4096)
        guard getpwuid_r(getuid(), &entry, &buffer, buffer.count, &result) == 0, result != nil,
              let shell = entry.pw_shell, shell.pointee != 0 else { return "/bin/zsh" }
        return String(cString: shell)
    }

    /// The shells of /etc/shells that are there and can be run.
    public static var registeredShells: [String] {
        ((try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }
    }

    public init(shell: String = "", folder: String? = nil, version: String, scripts: URL? = ShellLaunch.bundledScripts, setsUpServers: Bool = true,
                base: [String: String] = ProcessInfo.processInfo.environment) {
        executable = shell.isEmpty ? Self.loginShell : shell
        let name = (executable as NSString).lastPathComponent
        let home = base["HOME"] ?? NSHomeDirectory()
        self.folder = folder ?? home
        arguments = ["-" + name]

        var env = base
        // Left over from whatever started Mint; another terminal's values would mislead programs.
        for key in ["TERMINFO", "TERM_SESSION_ID", "ITERM_SESSION_ID", "ITERM_PROFILE", "KITTY_WINDOW_ID", "WEZTERM_PANE",
                    "GHOSTTY_RESOURCES_DIR", "TMUX", "STY", "SHLVL", "OLDPWD", "__CFBundleIdentifier", "MINT_SSH", "MINT_CONTROL", "MINT_REMOTE", "MINT_ZDOTDIR"] { env[key] = nil }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Mint"
        env["TERM_PROGRAM_VERSION"] = version
        env["SHELL"] = executable
        env["PWD"] = self.folder
        // Apps get no locale; without one, programs print question marks for accented letters.
        if env["LANG"] == nil, env["LC_ALL"] == nil, env["LC_CTYPE"] == nil { env["LC_CTYPE"] = "UTF-8" }

        if let scripts {
            if setsUpServers { env["MINT_SSH"] = scripts.appendingPathComponent("mint-ssh").path }
            switch name {
            case "fish":
                if setsUpServers {
                    let path = scripts.appendingPathComponent("fish/mint.fish").path
                    arguments += ["-C", "source '" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'") + "'"]
                }
            case "zsh":
                if let own = env["ZDOTDIR"] { env["MINT_ZDOTDIR"] = own }
                env["ZDOTDIR"] = scripts.appendingPathComponent("zsh").path
            case "bash":
                // --rcfile is only read by shells that are not login shells; the script does what
                // a login shell does.
                arguments = [name, "--rcfile", scripts.appendingPathComponent("bash/mint.bash").path]
            default: break
            }
        }
        environment = env
    }

    public static var bundledScripts: URL? { Bundle.module.url(forResource: "shell", withExtension: nil) }
}
