#!/usr/bin/env bash
set -euo pipefail
umask 077
source "$(dirname "$0")/lib/storage.sh"
source "$(dirname "$0")/lib/input.sh"
start_session
init_input

echo 'Check the model and serial. Disconnect unrelated drives. NEVER select the boot USB.'
prompt role 'Role (vault / backup / transfer): ' vault backup transfer
udevadm settle
lsblk -o PATH,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
if [[ -t 0 ]]; then
    candidates=()
    declare -A sequences=()
    while read -r disk; do
        if number=$(inspect_target "$disk"); then
            candidates+=("$disk")
            sequences[$disk]=$number
        fi
    done < <(lsblk -dnro PATH)
    choose_one input 'Eligible USB to erase (check contents first)' "${candidates[@]}"
else
    read -r input
fi
dev=$(realpath -e -- "$input")
seq=$(inspect_target "$dev") || {
    echo 'Refusing target. Check USB layout, mounts and write protection. Never erase a vault or boot drive.' >&2
    exit 1
}
if [[ -t 0 && ${sequences[$dev]} != "$seq" ]]; then exit 1; fi
lsblk -o PATH,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS "$dev"
echo "WARNING: ALL DATA on $dev will be lost. New role: ${role:?}."
if [[ -t 0 ]]; then
    confirm "ERASE ${role:?} $dev"
else
    confirm "$dev"
    confirm "ERASE ${role:?}"
fi
name=keyforge-$$-init
label=kf-$role
format_volume "$dev" "$seq" "$label"
udevadm settle
[[ $(cat "/sys/class/block/${dev##*/}/diskseq") == "$seq" ]]
cryptsetup isLuks --type luks2 "$dev"
uuid=$(cryptsetup luksUUID "$dev")
echo "LUKS2 created. Unlock it to create ext4. UUID: $uuid"
unlock_volume "$dev" "$name" "$uuid"
mappings+=("$name")
mkfs.ext4 -q -L "$label" "/dev/mapper/$name"
udevadm settle
[[ $(blkid -p -s TYPE -o value "/dev/mapper/$name") == ext4 ]]
cryptsetup close "$name"
mappings=()
udevadm settle
eligible "$(lsblk -nr -o TRAN,TYPE,FSTYPE,RO "$dev")"
echo "Ready: $role $dev (LUKS2 / ext4, closed). Record UUID: $uuid"
