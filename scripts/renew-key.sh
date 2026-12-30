#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
read -r -p 'Primary fingerprint OR space-separated subkey fingerprints: ' -a targets
read -r -p 'Validity from now (e.g. 3y or 0): ' expiry
renew "${fp:?}" "$expiry" "${targets[@]}"
finish_update
