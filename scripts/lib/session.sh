# shellcheck shell=bash
set -euo pipefail
umask 077
base=$(dirname "$0")
source "$base/lib/input.sh"
source "$base/lib/storage.sh"
source "$base/lib/agent.sh"
source "$base/lib/gpg.sh"
source "$base/lib/profiles.sh"
declare -a profiles

vault() {
    local name fresh=no
    open_volume vault
    list_profiles
    if [[ ${1:-} == new ]]; then
        while :; do
            prompt name 'New key name (1-32 ASCII letters/digits, _ or -, start with letter/digit): '
            fresh=no
            if [[ ! -e $work/vault/keys/$name ]]; then fresh=yes; fi
            if new_profile "$name"; then break; fi
            [[ -t 0 ]] || exit 1
        done
        # Used by finish_action in storage.sh.
        # shellcheck disable=SC2034
        if [[ $fresh == yes ]]; then pending_profile=$GNUPGHOME; fi
    else
        (( ${#profiles[@]} )) || { echo "No keys in vault." >&2; exit 1; }
        prompt name 'Key name: ' "${profiles[@]}"
        use_profile "$name"
        fp=$(primary)
        echo "$name: $fp"
        confirm "$fp"
    fi
}

transfer() {
    local mode out
    prompt mode 'Export public / daily (secret subkeys!) / ssh / skip: ' public daily ssh skip
    [[ $mode != skip ]] || return 0
    open_volume transfer
    out=$(mktemp -d "${work:?}/transfer/export.XXXXXXXX")
    export_key "$out" "$mode"
    echo "Saved in ${out##*/}"
}
# A menu action is sourced in a subshell of the session owner.
if [[ ${BASH_SOURCE[1]} == "$0" ]]; then
    start_session
    init_input
elif [[ ${0##*/} != menu.sh || -z ${work:-} ]] || (( ! BASH_SUBSHELL )); then
    echo 'Run this script with bash.' >&2
    return 1
fi

backup() {
    open_volume backup
    save_backup "$work/backup"
}

select_backup() {
    local name
    open_volume backup
    ls -1 "$work/backup"
    local -a dirs=("$work"/backup/*)
    prompt name 'Backup directory name: ' "${dirs[@]##*/}"
    generation=$(choose_generation "$work/backup" "$name")
    name=${generation##*/}
    verify_backup "$generation" "${name%%-*}"
    confirm "${name%%-*}"
}

finish_update() {
    gpg --with-subkey-fingerprint --list-secret-keys
    backup
    echo "Redistribute the updated public key and refresh daily machines."
    transfer
}
