#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
prompt preset 'Algorithm (rsa4096, nistp384, nistp521, hybrid for encr only, curve25519): ' "${ALGORITHMS[@]}" hybrid
uses=(sign auth encr)
if [[ ${preset:?} == hybrid ]]; then uses=(encr); fi
prompt usage "Usage (${uses[*]}): " "${uses[@]}"
prompt expiry 'Validity [1y]: '
add_subkey "${fp:?}" "${usage:?}" "${expiry:-1y}" "${preset:?}"
finish_update
