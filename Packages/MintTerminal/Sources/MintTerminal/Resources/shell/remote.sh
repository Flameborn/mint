# Runs on the server (see mint-ssh), with Mint's scripts in $d. They delete themselves when read.
SHELL="${SHELL:-/bin/sh}"
export SHELL COLORTERM=truecolor
printf '\033]133;C;cmdline_url=mint-remote-shell%%20%s\033\\' "${SHELL##*/}"
# sshd leaves the greeting out when it runs a command.
if [ ! -e "$HOME/.hushlogin" ]; then
    for f in /run/motd.dynamic /etc/motd; do [ -r "$f" ] && cat "$f"; done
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
