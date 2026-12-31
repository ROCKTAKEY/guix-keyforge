#!/usr/bin/env bash
set -euo pipefail
source scripts/lib/storage.sh
for row in 'sata disk crypto_LUKS 0' 'usb disk iso9660 0' 'usb disk crypto_LUKS 1' 'usb part crypto_LUKS 0' $'usb disk crypto_LUKS 0\n crypt ext4 0'; do
    if eligible "$row"; then exit 1; fi
done
eligible 'usb disk crypto_LUKS 0'
if open_volume vault /dev/null; then exit 1; fi

# Only fresh media or one ordinary factory FAT volume can be provisioned.
initializable 'usb disk 0' 'disk 0' '' '' ''
initializable 'usb disk 0' 'disk 0' '' vfat ''
initializable 'usb disk 0' $'disk 0\npart 0' '' dos exfat
for row in 'sata disk 0' 'usb disk 1' 'usb part 0' 'usb rom 0'; do
    if initializable "$row" 'disk 0' '' '' ''; then exit 1; fi
done
for signature in crypto_LUKS iso9660 ext4 swap gpt dos $'vfat\niso9660'; do
    if initializable 'usb disk 0' 'disk 0' '' "$signature" ''; then exit 1; fi
done
for child in crypto_LUKS iso9660 ext4 '' swap; do
    if initializable 'usb disk 0' $'disk 0\npart 0' '' dos "$child"; then exit 1; fi
done
if initializable 'usb disk 0' $'disk 0\npart 0' /mnt dos vfat; then exit 1; fi
if initializable 'usb disk 0' $'disk 0\npart 0\npart 0' '' dos vfat; then exit 1; fi
if initializable 'usb disk 0' $'disk 0\ncrypt 0' '' '' ''; then exit 1; fi

# A busy drive must retain its session record while other drives close.
# Never touch the host mount table.
(
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    mkdir "$work/vault" "$work/backup"
    touch "$work/vault.device" "$work/backup.device"
    cryptsetup() { exit 2; }
    mountpoint() { return 0; }
    umount() {
        case $1 in
            "$work/backup") return 1 ;;
            "$work/vault") return 0 ;;
            *) exit 2 ;;
        esac
    }
    sleep() { :; }
    if close_volumes </dev/null 2>"$work/error"; then exit 1; fi
    [[ -f $work/backup.device && ! -e $work/vault.device ]]
    grep -q 'DO NOT UNPLUG' "$work/error"
    grep -q 'cd /' "$work/error"
)

(
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    mkdir "$work"/{vault,backup,transfer,luks-agent}
    touch "$work"/{vault,backup,transfer}.device
    choose_one() { printf -v "$1" %s "$choice"; }
    mountpoint() { return 0; }
    umount() { [[ $1 == "$work/$choice" && $busy == no ]]; }
    cryptsetup() { exit 2; }
    choice=backup busy=yes
    if eject_volume; then exit 1; fi
    [[ -f $work/backup.device ]]
    busy=no
    eject_volume
    [[ ! -e $work/backup.device && -f $work/vault.device && -d $work/luks-agent ]]
    choice=transfer
    eject_volume
    [[ -d $work/vault && ! -e $work/transfer ]]
    stop_agent() { :; }
    choice=vault
    eject_volume
    [[ ! -d $work/luks-agent && ! -e $work/vault.device ]]
)

two=$'disk 0\npart 0\npart 0'
initializable 'usb disk 0' "$two" '' dos '' vfat
initializable 'usb disk 0' "$two" '' dos vfat vfat
for blocked in crypto_LUKS iso9660 ext4 swap gpt; do
    if initializable 'usb disk 0' "$two" '' "$blocked" '' vfat ||
        initializable 'usb disk 0' "$two" '' dos "$blocked" vfat ||
        initializable 'usb disk 0' "$two" '' dos '' "$blocked"; then exit 1; fi
done
if initializable 'usb disk 0' "$two" /mnt dos '' vfat; then exit 1; fi
