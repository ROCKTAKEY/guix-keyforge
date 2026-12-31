#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
protected_gpg "" "" --change-passphrase "${fp:?}"
gpgconf --kill gpg-agent
echo "Earlier backups and daily copies still use their old passphrases."
backup
