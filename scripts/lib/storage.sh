# shellcheck shell=bash
eligible() {
    [[ $1 == 'usb disk crypto_LUKS 0' ]]
}

confirm() {
    local answer
    read -r -p "Type $1 to continue: " answer
    [[ $answer == "$1" ]] || { echo "Cancelled." >&2; exit 1; }
}

open_volume() {
    local role=$1 dev=${2:-} uuid name path
    if [[ -z $dev ]]; then
        lsblk -o PATH,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
        read -r -p "$role USB (whole LUKS disk, e.g. /dev/sdb): " dev
    fi
    [[ -b $dev ]] || return 1
    dev=$(realpath -e "$dev")
    eligible "$(lsblk -nr -o TRAN,TYPE,FSTYPE,RO "$dev")" || {
        echo "Expected an unopened USB LUKS disk." >&2
        return 1
    }
    uuid=$(cryptsetup luksUUID "$dev")
    [[ -n $uuid && $uuid != "$first_uuid" ]] || return 1
    lsblk -d -o PATH,SIZE,MODEL,SERIAL,UUID "$dev"
    echo "$role: $dev ($uuid)"
    confirm "$dev"
    [[ $(cryptsetup luksUUID "$dev") == "$uuid" ]]
    name="keyforge-$$-$role"
    path=$work/$role
    mkdir "$path"
    cryptsetup open "$dev" "$name"
    mappings+=("$name")
    mount -t ext4 -o nodev,nosuid,noexec "/dev/mapper/$name" "$path"
    mounts+=("$path")
    if [[ -z $first_uuid ]]; then first_uuid=$uuid; fi
}

cleanup() {
    local rc=$? i home path
    trap - EXIT
    set +e
    for home in "$work"/tmp.*/home "$work/vault/gnupg"; do
        if [[ -d $home && ! -L $home ]]; then gpgconf --homedir "$home" --kill all; fi
    done
    if [[ ! -L $work/vault/keys ]]; then
        for path in "$work"/vault/keys/*; do
            if [[ ! -L $path && -d $path/gnupg && ! -L $path/gnupg ]]; then
                gpgconf --homedir "$path/gnupg" --kill all
            fi
        done
    fi
    if [[ $rc != 0 && -n ${pending_profile:-} ]]; then finish_profile; fi
    for ((i=${#mounts[@]}-1; i>=0; i--)); do
        umount "${mounts[i]}" || rc=1
    done
    for ((i=${#mappings[@]}-1; i>=0; i--)); do
        cryptsetup close "${mappings[i]}" || rc=1
    done
    # Never recursively remove a directory that could contain a mounted vault.
    rm -rf -- "$work"/tmp.*
    for path in "$work"/*; do [[ ! -d $path ]] || rmdir "$path"; done
    rmdir "$work" || echo "Check mounts: $work" >&2
    exit "$rc"
}

start_session() {
    [[ $EUID == 0 ]] || exit 1
    work=$(mktemp -d /run/keyforge.XXXXXXXX)
    mounts=() mappings=() first_uuid= pending_profile=
    trap cleanup EXIT
    trap 'exit 1' INT TERM HUP
    GPG_TTY=$(tty)
    export GPG_TTY
}

# Check the whole device tree, including signatures that udev may not expose.
initializable() {
    local disk=$1 tree=$2 mounted=$3 outer=$4 inner=$5
    [[ $disk == 'usb disk 0' && -z $mounted ]] || return 1
    case $tree in
        'disk 0') [[ -z $outer || $outer == vfat || $outer == exfat ]] ;;
        $'disk 0\npart 0') [[ $outer == dos && ( $inner == vfat || $inner == exfat ) ]] ;;
        *) return 1 ;;
    esac
}

# Print the kernel disk sequence number so a replacement at the same path
# between selection and confirmation is rejected.
inspect_target() {
    local dev=$1 seq disk tree mounted outer inner=
    [[ $dev =~ ^/dev/sd[a-z]+$ && -b $dev ]] || return 1
    seq=$(cat "/sys/class/block/${dev##*/}/diskseq") || return 1
    [[ $seq =~ ^[1-9][0-9]*$ ]] || return 1
    disk=$(lsblk -dnro TRAN,TYPE,RO "$dev") || return 1
    [[ $disk == 'usb disk 0' ]] || return 1
    tree=$(lsblk -nro TYPE,RO "$dev") || return 1
    mounted=$(lsblk -nro MOUNTPOINTS "$dev") || return 1
    outer=$(wipefs -ni -O TYPE "$dev" | sort -u) || return 1
    if [[ $tree == $'disk 0\npart 0' ]]; then
        local part
        part=$(lsblk -nrpo PATH "$dev" | tail -1) || return 1
        [[ $part == "${dev}1" ]] || return 1
        inner=$(wipefs -ni -O TYPE "$part" | sort -u) || return 1
    fi
    initializable "$disk" "$tree" "$mounted" "$outer" "$inner" || return 1
    echo "$seq"
}
