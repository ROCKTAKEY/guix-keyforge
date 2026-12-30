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
