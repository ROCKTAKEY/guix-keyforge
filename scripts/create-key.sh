#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/session.sh"
vault new
echo 'guix: RSA4096 C/S only. personal: P-521 C/S/A + experimental ML-KEM-1024/P-521 E.'
echo 'Other choices: custom, nistp384, nistp521, rsa4096, curve25519.'
read -r -p 'Preset (required): ' preset
[[ -n $preset ]] || exit 1
choices=()
if [[ $preset == custom ]]; then
    echo 'Choose rsa4096, nistp384, nistp521 or curve25519. Subkeys may also be none.'
    for use in certification signing authentication 'encryption (hybrid also available)'; do
        read -r -p "$use: " choice
        choices+=("$choice")
    done
fi
read -r -p 'Name <email>: ' uid
read -r -p 'Primary validity [2y] (0 = unlimited): ' cert
read -r -p 'Subkey validity [1y]: ' sub
[[ -n $uid && $uid != -* ]]
create_key "$uid" "${cert:-2y}" "${sub:-1y}" "$preset" "${choices[@]}"
gpg --with-subkey-fingerprint --list-secret-keys
backup
transfer
