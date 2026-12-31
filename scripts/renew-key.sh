#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
targets=()
choose_targets renew
read -r -p 'Validity from now (e.g. 3y or 0): ' expiry
renew "${fp:?}" "$expiry" "${targets[@]}"
finish_update
