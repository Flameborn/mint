# Mint's bash integration, read instead of ~/.bashrc (bash --rcfile). It loads what a login shell
# loads, then adds hooks that tell Mint where prompts, commands and exit statuses are (OSC 133)
# and the current folder (OSC 7). Works with macOS's own bash 3.2.
if [ -n "$MINT_REMOTE" ]; then
    # On a server this file is a temporary copy.
    rm -f "$MINT_REMOTE/mint.bash"; rmdir "$MINT_REMOTE"; unset MINT_REMOTE
fi
[ -r /etc/profile ] && . /etc/profile
if [ -r ~/.bash_profile ]; then . ~/.bash_profile
elif [ -r ~/.bash_login ]; then . ~/.bash_login
elif [ -r ~/.profile ]; then . ~/.profile
elif [ -r ~/.bashrc ]; then . ~/.bashrc
fi

# ssh with Mint's scripts (see mint-ssh), unless the user has their own.
if [ -n "$MINT_SSH" ] && ! declare -F ssh >/dev/null && ! alias ssh >/dev/null 2>&1; then
    ssh() { /bin/sh "$MINT_SSH" "$@"; }
fi

_mint_state=prompt
_mint_number=""
# Percent-encodes $1 into REPLY, byte by byte.
_mint_encode() {
    local LC_ALL=C text="$1" c i code
    REPLY=""
    for (( i = 0; i < ${#text}; i++ )); do
        c="${text:i:1}"
        case "$c" in
            [a-zA-Z0-9/._~-]) REPLY="$REPLY$c" ;;
            *) printf -v code '%d' "'$c"; printf -v code '%%%02X' "$(( code & 255 ))"; REPLY="$REPLY$code" ;;
        esac
    done
}
_mint_folder() {
    local REPLY
    _mint_encode "$PWD"
    printf '\e]7;file://%s%s\e\\' "$HOSTNAME" "$REPLY"
}
_mint_before_prompt() {
    local result=$?
    [ "$_mint_state" = running ] && printf '\e]133;D;%d\e\\' "$result"
    _mint_state=prompting
    _mint_folder
    case "$PS1" in
        *'133;A'*) ;;
        *) PS1='\[\e]133;A\e\\\]'"$PS1"'\[\e]133;B\e\\\]' ;;
    esac
    return "$result"
}
_mint_after_prompt() { _mint_state=prompt; }
_mint_before_command() {
    # The trap also runs for completions and for the commands of PROMPT_COMMAND itself.
    [ -n "$COMP_LINE" ] && return
    [ "$_mint_state" = prompt ] || return
    case "$BASH_COMMAND" in _mint_*) return ;; esac
    _mint_state=running
    # The whole line is in the history; one that was kept out of it (same number as before) is
    # known only by its first command.
    local line number REPLY command="$BASH_COMMAND"
    line="$(HISTTIMEFORMAT= builtin history 1)"
    line="${line#"${line%%[! ]*}"}"
    number="${line%%[!0-9]*}"
    if [ -n "$number" ] && [ "$number" != "$_mint_number" ]; then
        command="${line#"$number"}"
        command="${command#"${command%%[! *]*}"}"
    fi
    _mint_number="$number"
    _mint_encode "${command:0:2000}"
    printf '\e]133;C;cmdline_url=%s\e\\' "$REPLY"
}
PROMPT_COMMAND="_mint_before_prompt${PROMPT_COMMAND:+; $PROMPT_COMMAND}; _mint_after_prompt"
trap '_mint_before_command' DEBUG
