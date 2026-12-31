# shellcheck shell=bash
# A name is a local directory label. Only the full fingerprint identifies a key.
valid_name() {
    local LC_ALL=C
    [[ $1 != legacy && $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,31}$ ]]
}

# Older versions listed even empty homes, creating an empty keybox and trustdb.
# Refuse unknown files, agent material and symlinks even if gpg -K shows nothing.
unused_profile() (
    local dir=$1 home=$1/gnupg keys file
    local -a entries
    shopt -s dotglob nullglob
    [[ -d $dir && ! -L $dir && -r $dir && -x $dir ]] || return 1
    entries=("$dir"/*)
    (( ${#entries[@]} )) || return 0
    [[ ${#entries[@]} == 1 && -d $home && ! -L $home && -r $home && -x $home ]] || return 1
    entries=("$home"/*)
    (( ${#entries[@]} )) || return 0
    [[ ${#entries[@]} == 2 ]] || return 1
    for file in "$home/pubring.kbx" "$home/trustdb.gpg"; do
        [[ -f $file && ! -L $file ]] || return 1
    done
    keys=$(gpg --homedir "$home" --no-options --no-autostart --with-colons --list-keys) || return 1
    [[ $keys != *pub:* ]]
)

new_profile() {
    local root=${work:?}/vault/keys
    valid_name "$1" || { echo "Invalid or reserved name." >&2; return 1; }
    [[ ! -L $root ]] || return 1
    mkdir -p "$root" || return 1
    if [[ -e $root/$1 || -L $root/$1 ]]; then
        unused_profile "$root/$1" || {
            echo "Profile already contains data. Check the key list or choose another name." >&2
            return 1
        }
        echo "Reusing empty profile: $1"
    fi
    mkdir -p "$root/$1/gnupg" || return 1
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
        if unused_profile "$dir"; then continue; fi
        profiles+=("${dir##*/}")
    done
    for name in "${profiles[@]}"; do
        use_profile "$name"
        echo "=== $name ==="
        gpg --with-subkey-fingerprint --list-secret-keys
        show_protection || echo "Protection status unavailable." >&2
    done
}

# Publish a set only after every member has passed an independent restore.
save_all() (
    local stage name dest
    list_profiles
    (( ${#profiles[@]} )) || { echo "No keys in vault." >&2; exit 1; }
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

set_name() {
    [[ $1 =~ ^all-[0-9]{8}T[0-9]{6}Z-[a-zA-Z0-9]+$ ]]
}

choose_generation() {
    local dir=$1/$2 name
    local -a entries
    if set_name "$2"; then
        [[ -d $dir && ! -L $dir ]] || return 1
        local child
        local -a names=()
        for child in "$dir"/*; do
            [[ -d $child && ! -L $child ]] || continue
            [[ ${child##*/} == legacy ]] || valid_name "${child##*/}" || continue
            names+=("${child##*/}")
        done
        choose_one name 'Key in this backup' "${names[@]}" || return 1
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

# Stage both signatures on volatile storage before copying to the transfer USB.
write_transition() (
    local old=$1 new=$2 from=$3 to=$4 dest=$5 stage side name key out
    [[ $from != "$to" ]] || { echo 'Identical primary keys.' >&2; return 1; }
    stage=$(mktemp -d "${work:?}/tmp.XXXXXXXX")
    printf 'OpenPGP key transition (%s UTC)\nI am replacing primary key %s with primary key %s.\n' \
        "$(date -u +%F)" "$from" "$to" > "$stage/transition.txt"
    cat "$stage/transition.txt"
    echo "Sign this transition with both keys?"
    confirm y
    for side in old new; do
        if [[ $side == old ]]; then name=$old; key=$from; else name=$new; key=$to; fi
        use_profile "$name"
        [[ $(primary) == "$key" ]] || return 1
        gpg -a -o "$stage/$side.asc" --export "$key"
        protected_gpg "$stage/$side.sig" "" -u "$key" -b "$stage/transition.txt"
        gpg --verify "$stage/$side.sig" "$stage/transition.txt"
    done
    out=$(mktemp -d "$dest/transition.XXXXXXXX")
    cp "$stage"/* "$out/"
    echo "Verified both signatures. Saved in ${out##*/}"
)

# A failed backup or partially completed generation can leave the only
# copy of a key here. Remove only a provably empty, newly reserved home.
finish_profile() {
    local home=${pending_profile:-} dir name
    [[ -n $home ]] || return 0
    pending_profile=
    dir=${home%/gnupg}
    name=${dir##*/}
    valid_name "$name" && [[ $home == "${work:?}/vault/keys/$name/gnupg" &&
        ! -L $work/vault/keys && ! -L $dir && ! -L $home ]] || return 1
    rmdir "$home/private-keys-v1.d" "$home/openpgp-revocs.d" 2>/dev/null || :
    if unused_profile "$dir"; then
        rm -f -- "$home/pubring.kbx" "$home/trustdb.gpg" || return 1
        rmdir -- "$home" "$dir" || return 1
        echo "Removed empty profile: $name"
    else
        echo "Kept vault profile $name. Check the keys and backup before retrying." >&2
    fi
}

# Pending sets can contain complete secret keys. Never prune them automatically.
list_backups() {
    local dir name stamp count=0
    pending=()
    for dir in "${work:?}"/backup/{*,.pending.*}; do
        [[ -d $dir && ! -L $dir ]] || continue
        name=${dir##*/}
        if generation_name "$name" || set_name "$name"; then
            printf 'Published (verified when created): %s\n' "$name"
        elif [[ $name =~ ^\.pending\.[a-zA-Z0-9]{8}$ ]]; then
            stamp=$(date -u -r "$dir" '+%F %T UTC')
            printf 'Unfinished (last modified %s): %s\n' "$stamp" "$name"
            pending+=("$name")
        else
            continue
        fi
        ((count+=1))
    done
    if (( ! count )); then echo 'No backup generations found.'; fi
}

discard_pending() {
    local name path
    list_backups
    (( ${#pending[@]} )) || { echo 'No unfinished backups.'; return 0; }
    choose_one name 'Discard unfinished backup' --default-first cancel "${pending[@]}"
    [[ $name != cancel ]] || return 0
    [[ $name =~ ^\.pending\.[a-zA-Z0-9]{8}$ ]] || return 1
    path=$work/backup/$name
    echo "WARNING: $name may contain the only copy of a secret key. Verify another backup first."
    confirm 'DELETE pending'
    [[ -d $path && ! -L $path ]] || return 1
    rm -rf --one-file-system -- "$path"
    echo "Removed $name"
}

# Reserve permanent deletion for provably empty profiles. Retire all other
# profiles by moving the whole directory on the same encrypted filesystem.
manage_profile() {
    local root=${work:?}/vault dir name mode dest path
    local -a names=()
    choose_one mode 'Manage vault profiles' --default-first cancel remove recover
    case $mode in
        cancel) return 0 ;;
        remove) dir=$root/keys; dest=$root/retired ;;
        recover) dir=$root/retired; dest=$root/keys ;;
        *) return 1 ;;
    esac
    [[ ! -L $dir && ! -L $dest ]] || return 1
    for path in "$dir"/*; do
        [[ -d $path && ! -L $path ]] && valid_name "${path##*/}" || continue
        names+=("${path##*/}")
    done
    choose_one name 'Profile' "${names[@]}"
    valid_name "$name" || return 1
    path=$dir/$name
    if [[ $mode == remove ]] && unused_profile "$path"; then
        confirm "DELETE $name"
        unused_profile "$path" || return 1
        if [[ -d $path/gnupg ]]; then
            rm -f -- "$path/gnupg/pubring.kbx" "$path/gnupg/trustdb.gpg"
            rmdir "$path/gnupg"
        fi
        rmdir "$path"
        echo "Deleted empty profile $name"
        return 0
    fi
    [[ ! -e $dest/$name && ! -L $dest/$name ]] || {
        echo "Destination already contains $name." >&2; return 1
    }
    echo "Move $name to ${dest##*/}. Retired keys remain on the vault and are excluded from all backups."
    confirm "MOVE $name"
    stop_agent "$path/gnupg"
    mkdir -p "$dest"
    mv -T -- "$path" "$dest/$name"
}
