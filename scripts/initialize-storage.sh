#!/usr/bin/env bash
set -euo pipefail
umask 077
source "$(dirname "$0")/lib/storage.sh"
source "$(dirname "$0")/lib/input.sh"
start_session
init_input

echo 'Prepare ONE data USB. Disconnect unrelated drives. NEVER select the boot USB.'
prompt role 'Role (vault / backup / transfer): ' vault backup transfer
udevadm settle
lsblk -o PATH,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
read -r -p 'Whole USB disk path: ' input
dev=$(realpath -e -- "$input")
seq=$(inspect_target "$dev") || {
    echo 'Refusing target. Use a blank or single FAT USB disk, unmounted and writable.' >&2
    exit 1
}
lsblk -o PATH,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS "$dev"
echo "WARNING: ALL DATA on $dev will be lost. New role: ${role:?}."
confirm "$dev"
confirm "ERASE ${role:?}"
udevadm settle
[[ $(inspect_target "$dev") == "$seq" ]] || { echo 'Device changed. Aborting.' >&2; exit 1; }

name=keyforge-$$-init
label=kf-$role
cryptsetup luksFormat --type luks2 --verify-passphrase --label "$label" "$dev"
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
