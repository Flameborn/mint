import Foundation

/// What a tmux pane that Mint opens runs instead of the plain shell: the same shell with Mint's scripts,
/// as on servers (see mint-ssh). They are temporary files that delete themselves, and no setting
/// of tmux or of the user is changed.
public enum TmuxShell {
    /// As an argument for new-window, split-window or respawn-pane; nil when the scripts are not there.
    public static func argument(scripts: URL? = ShellLaunch.bundledScripts) -> String? {
        guard let command = command(scripts: scripts) else { return nil }
        return quoted(command)
    }

    static func quoted(_ command: String) -> String {
        // Between double quotes tmux looks at these three.
        "\"" + command.reduce(into: "") { if "\\\"$".contains($1) { $0 += "\\" }; $0.append($1) } + "\""
    }

    static func command(scripts: URL?) -> String? {
        func text(_ name: String) -> String? { scripts.flatMap { try? String(contentsOf: $0.appendingPathComponent(name), encoding: .utf8) } }
        guard let zsh = text("zsh/.zshenv"), let bash = text("bash/mint.bash"), let start = text("remote.sh") else { return nil }
        let code = """
        umask 077; d=$(mktemp -d 2>/dev/null) || exec "${SHELL:-/bin/sh}" -l
        MINT_TMUX=1
        cat > "$d/.zshenv" <<'MINT_END'
        \(zsh)MINT_END
        cat > "$d/mint.bash" <<'MINT_END'
        \(bash)MINT_END
        \(start)
        """
        // tmux gives this to its default shell, whichever that is: only plain quotes, no line ends.
        return "exec sh -c 'eval \"$(echo \(Data(code.utf8).base64EncodedString()) | (base64 -d 2>/dev/null || openssl base64 -d -A 2>/dev/null))\"; exec \"${SHELL:-/bin/sh}\" -l'"
    }
}
