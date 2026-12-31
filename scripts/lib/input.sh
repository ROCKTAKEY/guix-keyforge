# shellcheck shell=bash
# Readline sees ordinary fields only. Never feed confirmations, cryptsetup
# or pinentry through this helper. No history file, even on the vault.
init_input() {
    unset HISTFILE
    history -c
    if [[ -t 0 ]]; then
        # Read by the menu and the session cleanup trap.
        # shellcheck disable=SC2034
        input_tty=$(stty -g)
        set -o emacs
        bind -x '"\C-i":complete_field'
    fi
}

# Only offer values supplied by the current prompt, not shell expansions.
complete_field() {
    local item prefix=$READLINE_LINE common=
    local -a matches=()
    for item in "${candidates[@]}"; do
        [[ $item == "$prefix"* ]] || continue
        matches+=("$item")
        if (( ${#matches[@]} == 1 )); then common=$item; fi
        while [[ $item != "$common"* ]]; do common=${common%?}; done
    done
    if (( ${#matches[@]} > 1 )); then printf '\n%s\n' "${matches[*]}" >&2; fi
    if [[ $common ]]; then
        READLINE_LINE=$common
        READLINE_POINT=${#common}
    fi
}

prompt() {
    local dest=$1 label=$2 value item
    shift 2
    local -a candidates=("$@")
    while :; do
        read -e -r -p "$label" value || return $?
        if (( ! $# )); then
            printf -v "$dest" '%s' "$value"
            return 0
        fi
        for item; do
            if [[ $value == "$item" ]]; then
                printf -v "$dest" '%s' "$value"
                if [[ -t 0 ]]; then history -s "$value"; fi
                return 0
            fi
        done
        echo "Choose one of: $*" >&2
        [[ -t 0 ]] || return 1
    done
}

# shellcheck disable=SC2034
ALGORITHMS=(rsa4096 nistp384 nistp521 curve25519 ed25519)
