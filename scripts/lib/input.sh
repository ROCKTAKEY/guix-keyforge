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

# Display the actual values before selection. A number always means a row,
# even if a profile happens to have a numeric name.
choose_one() {
    local output=$1 question=$2 selected i default=no
    shift 2
    if [[ ${1:-} == --default-first ]]; then default=yes; shift; fi
    local -a rows=("$@") numbers=()
    (( $# )) || { echo "No choices available: $question" >&2; return 1; }
    for i in "${!rows[@]}"; do
        numbers+=("$((i+1))")
        printf '  %d) %s\n' "$((i+1))" "${rows[i]}" >&2
    done
    if (( $# == 1 )) || [[ $default == yes ]]; then
        numbers+=("")
        question+=" [Enter = 1]"
    fi
    prompt selected "$question: " "${numbers[@]}" "${rows[@]}" || return 1
    if [[ ! $selected ]]; then selected=1; fi
    for i in "${!rows[@]}"; do
        if [[ $selected == "$((i+1))" ]]; then selected=${rows[i]}; break; fi
    done
    printf -v "$output" '%s' "$selected"
}

# Map only displayed, non-revoked keys back to their full fingerprints.
choose_targets() {
    local mode=$1 listing id usage state i n label
    local -a ids=() choices=()
    listing=$(inventory) || return 1
    while read -r id usage _ _ state; do
        [[ -n $id && $state != revoked ]] || continue
        if [[ $id == "${fp:?}" ]]; then
            [[ $mode == renew ]] || continue
            label=primary
        else
            label=subkey
        fi
        ids+=("$id")
        printf '  %d) %s [%s] %s\n' "${#ids[@]}" "$label" "${usage^^}" "$id"
    done <<< "$listing"
    (( ${#ids[@]} )) || { echo 'No eligible keys.' >&2; return 1; }
    if [[ $mode == revoke ]]; then
        label='Subkey number to revoke'
    else
        label='Primary number or space-separated subkey numbers'
    fi
    while :; do
        read -r -p "$label: " -a choices || return 1
        targets=()
        for n in "${choices[@]}"; do
            for i in "${!ids[@]}"; do
                if [[ $n == "$((i+1))" && " ${targets[*]} " != *" ${ids[i]} "* ]]; then
                    targets+=("${ids[i]}")
                    break
                fi
            done
        done
        if (( ${#targets[@]} && ${#targets[@]} == ${#choices[@]} )); then
            if (( ${#targets[@]} == 1 )); then return 0; fi
            if [[ $mode == renew && " ${targets[*]} " != *" $fp "* ]]; then return 0; fi
        fi
        echo 'Select the displayed numbers. Renew the primary separately.' >&2
        [[ -t 0 ]] || return 1
    done
}
