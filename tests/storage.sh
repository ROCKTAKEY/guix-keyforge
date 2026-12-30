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
