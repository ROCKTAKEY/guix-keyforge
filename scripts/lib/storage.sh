# shellcheck shell=bash
show_disks() {
    lsblk -o PATH,TRAN,TYPE,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
}

eligible() {
    [[ $1 == 'usb disk crypto_LUKS 0' ]]
}

confirm() {
    local answer
    while :; do
        read -r -p "Type $1 to continue (Enter to cancel): " answer || exit 1
        [[ $answer == "$1" ]] && return 0
        [[ -t 0 && -n $answer ]] || { echo "Cancelled." >&2; exit 1; }
        echo "Confirmation did not match." >&2
    done
}

# Use a separate, short-lived agent. Only raw Assuan data goes into the
# pipe, never a shell variable, argument, history entry or passphrase file.
forget_luks() {
    local dir=${work:?}/luks-agent
    [[ -d $dir ]] || return 0
    stop_agent "$dir" || return 1
    rm -rf -- "$dir"
}

agent_unlock() {
    local dev=$1 name=$2 role=$3 dir=${work:?}/luks-agent launcher request
    local -a options=()
    case $role in
        vault)
            forget_luks || return 1
            mkdir -m 700 "$dir" || return 1
            launcher=$(realpath "$(dirname "${BASH_SOURCE[0]}")/menu-agent.sh") || return 1
            options=(--agent-program "$launcher|--pinentry-program=${frontend:?}")
            request='GET_PASSPHRASE --data keyforge:vault X X LUKS+vault' ;;
        backup)
            [[ -f $work/vault.device && -d $dir ]] || return 1
            options=(--no-autostart)
            request='GET_PASSPHRASE --data --no-ask keyforge:vault X X X' ;;
        *) return 1 ;;
    esac
    gpg-connect-agent -q --no-history --homedir "$dir" "${options[@]}" \
        '/datafile -' "$request" /bye |
        cryptsetup open "$dev" "$name" --tries 1 --key-file=-
}

unlock_volume() {
    local dev=$1 name=$2 uuid=$3 role=${4:-} rc
    while :; do
        [[ -n $uuid && $(cryptsetup luksUUID "$dev") == "$uuid" ]] || return 1
        if [[ ${0##*/} == menu.sh && $role == vault && ! -f $work/backup.device ]]; then
            agent_unlock "$dev" "$name" vault && return 0
            rc=$?
            forget_luks || return 1
        elif [[ ${0##*/} == menu.sh && $role == backup && -d $work/luks-agent ]]; then
            rc=0
            agent_unlock "$dev" "$name" backup || rc=$?
            forget_luks || return 1
            (( rc != 0 )) || return 0
            # Empty input (expired cache) or a different passphrase.
            (( rc == 1 || rc == 2 )) || return "$rc"
            echo 'Enter the backup USB passphrase.' >&2
            continue
        else
            cryptsetup open "$dev" "$name" --tries 1 --timeout 0 && return 0
            rc=$?
        fi
        [[ $rc == 2 && -t 0 ]] || return "$rc"
        echo "Unlock failed. Retry the passphrase or press Ctrl+C to cancel." >&2
    done
}

open_volume() {
    local role=$1 dev=${2:-} uuid name path record other selected_uuid=
    case $role in vault|backup|transfer) ;; *) return 1 ;; esac
    if [[ -n $dev && ! -b $dev ]]; then return 1; fi
    name="keyforge-${work##*.}-$role"
    path=$work/$role
    record=$work/$role.device
    if [[ -f $record ]]; then
        read -r dev uuid < "$record" || return 1
        findmnt -rn -M "$path" -S "/dev/mapper/$name" -t ext4 >/dev/null &&
            [[ $(cryptsetup luksUUID "$dev") == "$uuid" ]] || {
                echo "Lost $role volume. Quit and check the drive." >&2
                return 1
            }
        echo "Using open $role: $dev ($uuid)"
        return 0
    fi
    if [[ -z $dev ]]; then
        show_disks
        local disk transport type fs ro expected
        local -a disks=()
        local -A seen=()
        while read -r disk transport type fs ro expected; do
            [[ $transport == usb && $type == disk && $fs == crypto_LUKS &&
               $ro == 0 && -n $expected ]] || continue
            eligible "$(lsblk -nr -o TRAN,TYPE,FSTYPE,RO "$disk")" || continue
            disks+=("$disk")
            seen[$disk]=$expected
        done < <(lsblk -dnro PATH,TRAN,TYPE,FSTYPE,RO,UUID)
        if (( ! ${#disks[@]} )); then
            echo 'No unopened USB LUKS drive found. Already unlocked? Check lsblk and quit the original session.' >&2
            return 1
        fi
        choose_one dev "$role USB (check serial and UUID)" "${disks[@]}" || return 1
        selected_uuid=${seen[$dev]}
    fi
    [[ -b $dev ]] || return 1
    dev=$(realpath -e "$dev")
    eligible "$(lsblk -nr -o TRAN,TYPE,FSTYPE,RO "$dev")" || {
        echo "Expected an unopened USB LUKS disk." >&2
        if lsblk -nr -o TYPE "$dev" | grep -qx crypt; then
            echo "Already unlocked. Return to the original session and quit. Do not unplug or format this drive." >&2
            lsblk -o PATH,TYPE,MOUNTPOINTS "$dev" >&2
        fi
        return 1
    }
    uuid=$(cryptsetup luksUUID "$dev")
    [[ -n $uuid && ( -z $selected_uuid || $selected_uuid == "$uuid" ) ]] || {
        echo 'USB changed. Select the drive again.' >&2
        return 1
    }
    for other in "$work"/*.device; do
        [[ -f $other ]] || continue
        [[ $(cat "$other") != *" $uuid" ]] || return 1
    done
    lsblk -d -o PATH,SIZE,MODEL,SERIAL,UUID "$dev"
    echo "$role: $dev ($uuid)"
    [[ $(cryptsetup luksUUID "$dev") == "$uuid" ]]
    mkdir "$path"
    if ! unlock_volume "$dev" "$name" "$uuid" "$role"; then
        # A signal or agent shutdown error can arrive just after device open.
        close_volume "$role"
        return 1
    fi
    mount -t ext4 -o nodev,nosuid,noexec "/dev/mapper/$name" "$path"
    printf '%s %s\n' "$dev" "$uuid" > "$record"
}

stop_agent() {
    if [[ -d $1 && ! -L $1 ]]; then
        gpgconf --homedir "$1" --kill all
    fi
}

finish_action() {
    local rc=${1:-$?} home path failed=0
    set +e
    if [[ ${2:-} != menu || ! -f $work/vault.device || -f $work/backup.device ]]; then
        forget_luks || failed=1
    fi
    # Verification homes are disposable even during a long menu session.
    for home in "$work"/tmp.*/home; do stop_agent "$home" || failed=1; done
    if [[ -n ${changing_home:-} ]]; then stop_agent "$changing_home" || failed=1; fi
    if [[ $rc != 0 && -n ${pending_profile:-} ]]; then
        stop_agent "$pending_profile" || failed=1
        finish_profile || failed=1
    fi
    if [[ ${2:-} != menu ]]; then
        stop_agent "$work/vault/gnupg" || failed=1
        if [[ ! -L $work/vault/keys ]]; then
            for path in "$work"/vault/keys/*; do
                [[ ! -L $path ]] || continue
                stop_agent "$path/gnupg" || failed=1
            done
        fi
    fi
    if (( failed )); then
        echo 'Agent cleanup incomplete. Quit and check the session before leaving.' >&2
        return 1
    fi
    rm -rf -- "$work"/tmp.*
}

close_volume() {
    local role=$1 path=$work/$1 name=keyforge-${work##*.}-$1
    [[ -d $path ]] || return 0
    if mountpoint -q "$path"; then
        umount "$path" || return 1
    fi
    if [[ -b /dev/mapper/$name ]]; then
        cryptsetup close "$name" || return 1
    fi
    rm -f -- "$work/$role.device"
    rmdir "$path"
}

close_volumes() {
    local role answer retried=no status
    local -a pending=(transfer backup vault) failed
    while :; do
        failed=()
        for role in "${pending[@]}"; do
            close_volume "$role" || failed+=("$role")
        done
        (( ${#failed[@]} )) || return 0
        echo "DO NOT UNPLUG. Could not close: ${failed[*]} under $work" >&2
        echo "Close files and run 'cd /' in other consoles using these drives." >&2
        # Retry transient device-busy errors even at EOF or on idle timeout.
        if [[ $retried == yes ]]; then
            [[ -t 0 ]] || return 1
            status=0
            read -r -t 10 -p 'Retrying in 10s. Enter to retry now, LEAVE to exit with drives still open: ' answer || status=$?
            (( status == 0 || status > 128 )) || return 1
            if (( status == 0 )) && [[ $answer == LEAVE ]]; then return 1; fi
        fi
        retried=yes
        pending=("${failed[@]}")
        sleep 1
    done
}

cleanup() {
    local rc=$? i
    trap '' INT
    trap - EXIT
    set +e
    if [[ -n ${input_tty:-} ]]; then stty "$input_tty"; fi
    finish_action "$rc" || rc=1
    close_volumes || rc=1
    for ((i=${#mappings[@]}-1; i>=0; i--)); do
        cryptsetup close "${mappings[i]}" || rc=1
    done
    # Never recursively remove a directory that could contain a mounted vault.
    if ! rmdir "$work"; then
        echo "Cleanup incomplete. Check lsblk before unplugging. Session: $work" >&2
        rc=1
    fi
    exit "$rc"
}

start_session() {
    [[ $EUID == 0 ]] || exit 1
    work=$(mktemp -d /run/keyforge.XXXXXXXX)
    mappings=() pending_profile='' changing_home=''
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 1' TERM HUP
    GPG_TTY=$(tty)
    export GPG_TTY
}

# Check the whole device tree, including signatures that udev may not expose.
initializable() {
    local disk=$1 tree=$2 mounted=$3 outer=$4 inner=$5 second=${6:-}
    [[ $disk == 'usb disk 0' && -z $mounted ]] || return 1
    case $tree in
        'disk 0') [[ -z $outer || $outer == vfat || $outer == exfat ]] ;;
        $'disk 0\npart 0') [[ $outer == dos && ( $inner == vfat || $inner == exfat ) ]] ;;
        # Some diagnostic sticks have a small boot area followed by FAT.
        $'disk 0\npart 0\npart 0')
            [[ $outer == dos && ( -z $inner || $inner == vfat ) && $second == vfat ]] ;;
        *) return 1 ;;
    esac
}

# Print the kernel disk sequence number so a replacement at the same path
# between selection and confirmation is rejected.
inspect_target() {
    local dev=$1 seq disk tree mounted outer inner='' second=''
    [[ $dev =~ ^/dev/sd[a-z]+$ && -b $dev ]] || return 1
    seq=$(cat "/sys/class/block/${dev##*/}/diskseq") || return 1
    [[ $seq =~ ^[1-9][0-9]*$ ]] || return 1
    disk=$(lsblk -dnro TRAN,TYPE,RO "$dev") || return 1
    [[ $disk == 'usb disk 0' ]] || return 1
    tree=$(lsblk -nro TYPE,RO "$dev") || return 1
    mounted=$(lsblk -nro MOUNTPOINTS "$dev") || return 1
    outer=$(wipefs -ni -O TYPE "$dev" | sort -u) || return 1
    if [[ $tree == $'disk 0\npart 0' || $tree == $'disk 0\npart 0\npart 0' ]]; then
        local paths
        paths=$(lsblk -nrpo PATH "$dev") || return 1
        if [[ $tree == $'disk 0\npart 0' ]]; then
            [[ $paths == "$dev"$'\n'"${dev}1" ]] || return 1
        else
            [[ $paths == "$dev"$'\n'"${dev}1"$'\n'"${dev}2" ]] || return 1
            second=$(wipefs -ni -O TYPE "${dev}2" | sort -u) || return 1
        fi
        inner=$(wipefs -ni -O TYPE "${dev}1" | sort -u) || return 1
    fi
    initializable "$disk" "$tree" "$mounted" "$outer" "$inner" "$second" || return 1
    echo "$seq"
}

eject_volume() {
    local role
    local -a opened=()
    for role in vault backup transfer; do
        if [[ -f $work/$role.device ]]; then opened+=("$role"); fi
    done
    choose_one role 'Drive to close' "${opened[@]}" || return 1
    # Vault agents may hold files open. Leave them alone for other drives.
    if [[ $role == vault ]]; then (finish_action 0) || return 1; fi
    if [[ ! -d $work/$role ]] || ! close_volume "$role"; then
        echo "DO NOT UNPLUG $role. Close files and retry eject." >&2
        return 1
    fi
    echo "Closed $role. Safe to unplug."
}

format_volume() {
    local dev=$1 seq=$2 label=$3 rc
    local -a options=()
    # The interactive caller already confirmed the device and ERASE phrase.
    # Keep double entry enabled even when suppressing the extra YES prompt.
    if [[ -t 0 ]]; then options=(--batch-mode); fi
    while :; do
        udevadm settle || return 1
        [[ $(inspect_target "$dev") == "$seq" ]] || {
            echo 'Device changed. Aborting.' >&2
            return 1
        }
        cryptsetup luksFormat --type luks2 --verify-passphrase "${options[@]}" --label "$label" "$dev" && return 0
        rc=$?
        [[ $rc == 2 && -t 0 ]] || return "$rc"
        echo 'Passphrase rejected. Enter both again or press Ctrl+C to cancel.' >&2
    done
}
