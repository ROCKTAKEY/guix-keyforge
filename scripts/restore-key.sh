#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
select_backup
vault new
restore_backup "${generation:?}"
gpg --with-subkey-fingerprint --list-secret-keys
