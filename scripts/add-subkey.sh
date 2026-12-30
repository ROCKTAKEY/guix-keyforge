#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
read -r -p 'Preset [curve25519] (C/S/A: Ed25519, E: cv25519) / rsa4096: ' preset
read -r -p 'Usage (sign / auth / encr): ' usage
read -r -p 'Validity (e.g. 3y): ' expiry
add_subkey "${fp:?}" "$usage" "$expiry" "$preset"
finish_update
