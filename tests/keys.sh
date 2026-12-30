#!/usr/bin/env bash
set -euo pipefail
umask 077
work=$(mktemp -d /dev/shm/kf.XXXXXXXX)
cleanup() { for h in "$work"/*/home; do gpgconf --homedir "$h" --kill all || :; done; rm -rf "$work"; }
trap cleanup EXIT
export GNUPGHOME=$work/original/home
mkdir -p "$GNUPGHOME"
gpg() { command gpg --batch --pinentry-mode loopback --passphrase '' "${clock[@]}" "$@"; }
clock=()
source scripts/lib/gpg.sh
create_key 'Test <test@example.invalid>' 0 3y
if (create_key duplicate 0 3y); then exit 1; fi
fp=$(primary)
[[ ${#fp} == 40 ]]
[[ $(inventory | gawk '{print $2}' | paste -sd,) == c,s,a,e ]]
mkdir "$work/out"
export_key "$work/out" daily
export_key "$work/out" ssh
grep -q '^ssh-ed25519 ' "$work/out/id.pub"
echo example > "$work/plain"
GNUPGHOME=$work/public/home
mkdir -p "$GNUPGHOME"
gpg --import "$work/out/public.asc"
[[ -z $(inventory) ]]
gpg --trust-model always -r "$fp" -o "$work/cipher" -e "$work/plain"
GNUPGHOME=$work/daily/home
mkdir -p "$GNUPGHOME"
gpg --import "$work/out/daily.asc"
if gpg --quick-add-key "$fp" ed25519 sign 1y; then exit 1; fi
gpg -o "$work/sig" -b "$work/plain"
gpg -d "$work/cipher" | cmp - "$work/plain"
GNUPGHOME=$work/public/home gpg --verify "$work/sig" "$work/plain"
if command -v git >/dev/null && command -v ssh-add >/dev/null; then
    source tests/daily.sh
else
    echo "Git and SSH agent checks skipped (install git and openssh)" >&2
fi
