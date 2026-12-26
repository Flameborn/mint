# Runs on the server (see mint-ssh), with Mint's scripts in $d. They delete themselves when read.
# Also in the tmux panes that Mint opens (see TmuxShell), then with MINT_TMUX set.
SHELL="${SHELL:-/bin/sh}"
export SHELL COLORTERM=truecolor
if [ -n "$MINT_TMUX" ]; then
    # MINT_SSH is of the terminal that tmux was first started in.
    unset MINT_TMUX MINT_SSH MINT_CONTROL
else
    # The terminal too, so that Mint can ask whether a password is typed there.
    printf '\033]133;C;cmdline_url=mint-remote-shell%%20%s%%20%s\033\\' "${SHELL##*/}" "$(tty)"
    # sshd leaves the greeting out when it runs a command.
    if [ ! -e "$HOME/.hushlogin" ]; then
        for f in /run/motd.dynamic /etc/motd; do [ -r "$f" ] && cat "$f"; done
    fi
fi
case "${SHELL##*/}" in
    zsh)
        rm -f "$d/mint.bash"
        [ -n "${ZDOTDIR+x}" ] && export MINT_ZDOTDIR="$ZDOTDIR"
        export ZDOTDIR="$d" MINT_REMOTE="$d"
        exec "$SHELL" -l ;;
    bash)
        rm -f "$d/.zshenv"
        export MINT_REMOTE="$d"
        exec "$SHELL" --rcfile "$d/mint.bash" ;;
    *)
        # Fish tells all this by itself since version 4; others go without.
        rm -f "$d/.zshenv" "$d/mint.bash"; rmdir "$d"
        exec "$SHELL" -l ;;
esac
