# shellcheck shell=bash
set -euo pipefail
umask 077
base=$(dirname "$0")
source "$base/lib/storage.sh"
source "$base/lib/gpg.sh"
source "$base/lib/profiles.sh"
declare -a profiles

vault() {
    local name fresh=no
    open_volume vault
    list_profiles
    if [[ ${1:-} == new ]]; then
        read -r -p 'New key name (1-32 ASCII letters/digits, _ or -, start with letter/digit): ' name
        if [[ ! -e $work/vault/keys/$name ]]; then fresh=yes; fi
        new_profile "$name"
        if [[ $fresh == yes ]]; then pending_profile=$GNUPGHOME; fi
    else
        (( ${#profiles[@]} )) || { echo "No keys in vault." >&2; exit 1; }
        read -r -p 'Key name: ' name
        use_profile "$name"
        fp=$(primary)
        echo "$name: $fp"
        confirm "$fp"
    fi
}

transfer() {
    local mode out
    read -r -p 'Export public / daily (secret subkeys!) / ssh / skip: ' mode
    [[ $mode != skip ]] || return 0
    open_volume transfer
    out=$(mktemp -d "${work:?}/transfer/export.XXXXXXXX")
    export_key "$out" "$mode"
    echo "Saved in ${out##*/}"
}
start_session

backup() {
    open_volume backup
    save_backup "$work/backup"
}

select_backup() {
    local name
    open_volume backup
    ls -1 "$work/backup"
    read -r -p 'Backup directory name: ' name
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
