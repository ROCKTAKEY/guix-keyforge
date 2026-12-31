#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/session.sh"
vault new
echo 'guix: RSA4096 C/S only. personal: P-521 C/S/A + experimental ML-KEM-1024/P-521 E.'
echo 'Other choices: custom, nistp384, nistp521, rsa4096, curve25519.'
prompt preset 'Preset (required): ' guix personal custom "${ALGORITHMS[@]}"
choices=()
if [[ ${preset:?} == custom ]]; then
    echo 'Choose rsa4096, nistp384, nistp521 or curve25519. Subkeys may also be none.'
    for use in certification signing authentication encryption; do
        options=("${ALGORITHMS[@]}")
        if [[ $use != certification ]]; then options+=(none); fi
        if [[ $use == encryption ]]; then options+=(hybrid); fi
        prompt choice "$use (${options[*]}): " "${options[@]}"
        choices+=("$choice")
    done
fi
while :; do
    prompt uid 'Name <email>: '
    [[ -n $uid && $uid != -* ]] && break
    echo 'Enter a name that does not start with a dash.' >&2
    [[ -t 0 ]] || exit 1
done
prompt cert 'Primary validity [2y] (0 = unlimited): '
prompt sub 'Subkey validity [1y]: '
create_key "$uid" "${cert:-2y}" "${sub:-1y}" "${preset:?}" "${choices[@]}"
gpg --with-subkey-fingerprint --list-secret-keys
if [[ -t 0 ]]; then
    choose_one protection "Subkey protection" --default-first keep change
    if [[ ${protection:?} == change ]]; then edit_subkeys; fi
fi
backup
transfer
