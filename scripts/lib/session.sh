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
        choose_one name 'Key' "${profiles[@]}"
        use_profile "$name"
        fp=$(primary)
        echo "$name: $fp"
    fi
}

transfer() {
    local mode out
    choose_one mode 'Export (daily includes secret subkeys)' --default-first skip public daily ssh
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
    local dir
    local -a dirs=()
    for dir in "$work"/backup/*; do
        [[ -d $dir && ! -L $dir ]] || continue
        if generation_name "${dir##*/}" || set_name "${dir##*/}"; then dirs+=("${dir##*/}"); fi
    done
    if (( ! ${#dirs[@]} )); then
        echo 'No published backups. Use backups to inspect unfinished generations.' >&2
        return 1
    fi
    choose_one name 'Backup generation' "${dirs[@]}"
    generation=$(choose_generation "$work/backup" "$name")
    name=${generation##*/}
    verify_backup "$generation" "${name%%-*}"
    echo "Verified primary: ${name%%-*}"
}

finish_update() {
    gpg --with-subkey-fingerprint --list-secret-keys
    backup
    echo "Redistribute the updated public key and refresh daily machines."
    transfer
}

export_all() (
    local mode name stage
    open_volume vault
    list_profiles
    (( ${#profiles[@]} )) || { echo 'No keys in vault.' >&2; return 1; }
    choose_one mode 'Export ALL profiles (daily includes secret subkeys)' --default-first skip public daily ssh
    [[ $mode != skip ]] || return 0
    open_volume transfer
    stage=$(mktemp -d "${work:?}/transfer/.export.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    for name in "${profiles[@]}"; do
        use_profile "$name"
        if [[ $mode == ssh ]] && ! gpg --with-colons --list-keys | gawk -F: '$1=="pub" && $12~/A/{ok=1} END{exit !ok}'; then
            echo "Skipping $name (no active authentication key)."
            continue
        fi
        mkdir "$stage/$name"
        echo "Exporting $name"
        export_key "$stage/$name" "$mode"
    done
    compgen -G "$stage/*" >/dev/null || { echo 'Nothing to export.' >&2; return 1; }
    mv -T "$stage" "$work/transfer/export.${stage##*.}"
    echo "Saved in export.${stage##*.}/<profile>/"
)
