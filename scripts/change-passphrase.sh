#!/usr/bin/env bash
set -eu
source "$(dirname "$0")/lib/session.sh"
vault
changing_home=${GNUPGHOME:?}
protected_gpg "" "" --change-passphrase "${fp:?}"
gpgconf --homedir "$changing_home" --kill gpg-agent
unset changing_home
echo "Earlier backups and daily copies still use their old passphrases."
backup
