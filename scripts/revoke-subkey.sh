#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
read -r -p 'Subkey fingerprint to revoke: ' target
subkey_index "$target" >/dev/null
prompt reason 'Reason (0 unspecified, 1 superseded, 2 compromised, 3 retired): ' 0 1 2 3
echo "Permanent revocation: $target"
confirm REVOKE
revoke "${fp:?}" "$target" "${reason:?}"
finish_update
