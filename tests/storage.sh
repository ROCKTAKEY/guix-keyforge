#!/usr/bin/env bash
set -euo pipefail
source scripts/lib/storage.sh
for row in 'sata disk crypto_LUKS 0' 'usb disk iso9660 0' 'usb disk crypto_LUKS 1' 'usb part crypto_LUKS 0' $'usb disk crypto_LUKS 0\n crypt ext4 0'; do
    if eligible "$row"; then exit 1; fi
done
eligible 'usb disk crypto_LUKS 0'
if open_volume vault /dev/null; then exit 1; fi
