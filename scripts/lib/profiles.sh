# shellcheck shell=bash
# A name is a local directory label. Only the full fingerprint identifies a key.
valid_name() {
    local LC_ALL=C
    [[ $1 != legacy && $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,31}$ ]]
}

new_profile() {
    local root=${work:?}/vault/keys
    valid_name "$1" || { echo "Invalid or reserved name." >&2; return 1; }
    [[ ! -L $root ]] || return 1
    mkdir -p "$root" || return 1
    mkdir "$root/$1" || return 1
    mkdir "$root/$1/gnupg" || return 1
    export GNUPGHOME=$root/$1/gnupg
}

use_profile() {
    local root=${work:?}/vault home
    if [[ $1 == legacy ]]; then
        home=$root/gnupg
    else
        valid_name "$1" || return 1
        [[ ! -L $root/keys && ! -L $root/keys/$1 ]] || return 1
        home=$root/keys/$1/gnupg
    fi
    [[ -d $home && ! -L $home ]] || return 1
    export GNUPGHOME=$home
}

list_profiles() {
    local dir name
    profiles=()
    [[ ! -L ${work:?}/vault/keys ]] || return 1
    if [[ -e $work/vault/gnupg || -L $work/vault/gnupg ]]; then
        profiles+=(legacy)
    fi
    for dir in "$work"/vault/keys/*; do
        [[ -e $dir || -L $dir ]] || continue
        profiles+=("${dir##*/}")
    done
    for name in "${profiles[@]}"; do
        use_profile "$name"
        echo "=== $name ==="
        gpg --with-subkey-fingerprint --list-secret-keys
    done
}

# Publish a set only after every member has passed an independent restore.
save_all() (
    local stage name dest
    list_profiles
    (( ${#profiles[@]} )) || { echo "No keys in vault." >&2; exit 1; }
    confirm ALL
    stage=$(mktemp -d "$1/.pending.XXXXXXXX")
    for name in "${profiles[@]}"; do
        use_profile "$name"
        mkdir "$stage/$name"
        save_backup "$stage/$name"
    done
    dest="$1/all-$(date -u +%Y%m%dT%H%M%SZ)-${stage##*.}"
    mv -T "$stage" "$dest"
    echo "Verified set: ${dest##*/}"
)

generation_name() {
    [[ $1 =~ ^[0-9A-F]{40,}-[0-9]{8}T[0-9]{6}Z-[a-zA-Z0-9]+$ ]]
}

choose_generation() {
    local dir=$1/$2 name
    local -a entries
    if [[ $2 =~ ^all-[0-9]{8}T[0-9]{6}Z-[a-zA-Z0-9]+$ ]]; then
        [[ -d $dir && ! -L $dir ]] || return 1
        ls -1 "$dir" >&2
        read -r -p 'Key name in this backup: ' name
        [[ $name == legacy ]] || valid_name "$name" || return 1
        [[ -d $dir/$name && ! -L $dir/$name ]] || return 1
        entries=("$dir/$name"/*)
        [[ ${#entries[@]} == 1 ]] || return 1
        dir=${entries[0]}
    else
        generation_name "$2" || return 1
    fi
    name=${dir##*/}
    generation_name "$name" || return 1
    [[ -d $dir && ! -L $dir ]] || return 1
    echo "$dir"
}
