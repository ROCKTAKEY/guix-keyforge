#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
read -r -p 'Algorithm (rsa4096, nistp384, nistp521, hybrid for encr only, curve25519): ' preset
[[ -n $preset ]] || exit 1
read -r -p 'Usage (sign / auth / encr): ' usage
read -r -p 'Validity [1y]: ' expiry
add_subkey "${fp:?}" "$usage" "${expiry:-1y}" "$preset"
finish_update
