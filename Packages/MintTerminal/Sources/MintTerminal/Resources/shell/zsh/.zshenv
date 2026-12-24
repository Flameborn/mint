# Mint's zsh integration. Mint starts zsh with ZDOTDIR set to this folder; this file puts the
# user's own ZDOTDIR back at once, so zsh reads all their files as usual, and adds hooks that tell
# Mint where prompts, commands and exit statuses are (OSC 133) and the current folder (OSC 7).
if [[ -n "${MINT_ZDOTDIR+x}" ]]; then
    export ZDOTDIR="$MINT_ZDOTDIR"
    unset MINT_ZDOTDIR
else
    unset ZDOTDIR
fi
if [[ -n "$MINT_REMOTE" ]]; then
    # On a server this file is a temporary copy.
    rm -f "$MINT_REMOTE/.zshenv"; rmdir "$MINT_REMOTE"; unset MINT_REMOTE
fi
[[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]] && source "${ZDOTDIR:-$HOME}/.zshenv"

if [[ -o interactive ]]; then
    typeset -g _mint_running=""
    # Percent-encodes $1 into REPLY, byte by byte.
    _mint_encode() {
        emulate -L zsh
        local LC_ALL=C text="$1" c code
        local -i i
        REPLY=""
        for (( i = 1; i <= ${#text}; i++ )); do
            c="${text[i]}"
            case "$c" in
                [a-zA-Z0-9/._~-]) REPLY+="$c" ;;
                *) printf -v code '%%%02X' "'$c"; REPLY+="$code" ;;
            esac
        done
    }
    _mint_folder() {
        local REPLY
        _mint_encode "$PWD"
        printf '\e]7;file://%s%s\e\\' "$HOST" "$REPLY"
    }
    _mint_precmd() {
        local -i result=$?
        [[ -n "$_mint_running" ]] && printf '\e]133;D;%d\e\\' $result
        _mint_running=""
        # ssh with Mint's scripts (see mint-ssh), unless the user's files made their own.
        if [[ -n "$MINT_SSH" && -z "$_mint_ssh" ]]; then
            typeset -g _mint_ssh=1
            (( $+functions[ssh] + $+aliases[ssh] )) || function ssh { /bin/sh "$MINT_SSH" "$@" }
        fi
        _mint_folder
        # Around the prompt, again each time, because themes build PS1 anew.
        if [[ "$PS1" != *'133;A'* ]]; then
            PS1=$'%{\e]133;A\e\\%}'"$PS1"$'%{\e]133;B\e\\%}'
        fi
    }
    _mint_preexec() {
        _mint_running=1
        local REPLY
        _mint_encode "${1[1,2000]}"
        printf '\e]133;C;cmdline_url=%s\e\\' "$REPLY"
    }
    typeset -ga precmd_functions preexec_functions
    precmd_functions=(_mint_precmd $precmd_functions)
    preexec_functions+=(_mint_preexec)
fi
