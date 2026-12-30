#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault new
read -r -p 'Preset [curve25519] (C/S/A: Ed25519, E: cv25519) / rsa4096: ' preset
read -r -p 'Name <email>: ' uid
read -r -p 'Primary validity (0 = unlimited): ' cert
read -r -p 'Subkey validity (e.g. 3y): ' sub
[[ -n $uid && $uid != -* && -n $cert && -n $sub ]]
create_key "$uid" "$cert" "$sub" "$preset"
gpg --with-subkey-fingerprint --list-secret-keys
backup
transfer
