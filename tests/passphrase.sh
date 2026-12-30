#!/usr/bin/env bash
# Empty -> protected. Never pass a real passphrase through this test.
set -euo pipefail
export GNUPGHOME
GNUPGHOME=$(mktemp -d /dev/shm/kf.XXXXXXXX)
trap 'gpgconf --kill all; rm -rf "$GNUPGHOME"' EXIT
gpg() { command gpg --batch --pinentry-mode loopback "$@"; }
gpg --passphrase '' --quick-gen-key Test ed25519 sign 1y
fp=$(gpg --with-colons -K | gawk -F: '$1=="fpr" {print $10}')
head -c 24 /dev/urandom | base64 > "$GNUPGHOME/test-input"
gpg --passphrase-file "$GNUPGHOME/test-input" --change-passphrase "$fp"
gpgconf --kill all
if echo test | gpg --passphrase '' -b >/dev/null; then exit 1; fi
echo test | gpg --passphrase-file "$GNUPGHOME/test-input" -b >/dev/null
