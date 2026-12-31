#!/usr/bin/env bash
set -euo pipefail
umask 077
work=$(mktemp -d /dev/shm/kf.XXXXXXXX)
finish() {
    for h in "$work"/*/home "$work"/vault/keys/*/gnupg; do
        if [[ -d $h ]]; then gpgconf --homedir "$h" --kill all; fi
    done
    rm -rf "$work"
}
trap finish EXIT
export XDG_CACHE_HOME=$work/cache GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
credentials=(--passphrase '')
gpg() { command gpg --batch --pinentry-mode loopback "${credentials[@]}" "$@"; }
source scripts/lib/gpg.sh
source scripts/lib/profiles.sh
mkdir "$work"/{vault,backup,out}
uid='Test <test@example.invalid>'
new_profile guix
create_key "$uid" 2y 1y guix
old=$(primary)
[[ $(inventory | cut -d' ' -f2 | paste -sd,) == c,s ]]
gpg --with-colons -K | gawk -F: '/^ss?b:|^sec:/ {if ($3!=4096 || $4!=1) exit 1}'
save_backup "$work/backup"
sign=$(inventory | gawk '$2=="s"{print $1}')
(
    gpg -a --export "$old" > "$work/test.key"
    export GNUPGHOME=$work/guix/home
    mkdir -p "$GNUPGHOME"
    # Only the daily subkey signs both commits.
    GNUPGHOME=$work/vault/keys/guix/gnupg gpg --export-secret-subkeys "$old" | gpg --import
    git init -q -b main "$work/channel"
    cd "$work/channel"
    git config user.name Test
    git config user.email test@example.invalid
    cp ../test.key .
    echo "(authorizations (version 0) ((\"$sign\" (name \"Test\"))))" > .guix-authorizations
    git add .
    git commit -qS"$sign!" -m introduction
    git branch keyring
    git commit -qS"$sign!" --allow-empty -m update
    git verify-commit HEAD
    guix git authenticate "$(git rev-parse HEAD~)" "$sign" -k keyring
)
new_profile personal
create_key "$uid" 2y 1y personal
fp=$(primary)
[[ $fp != "$old" ]]
curves() { gpg --with-colons -K | gawk -F: '/^sec:|^ssb:/{print $17}' | paste -sd,; }
[[ $(curves) == nistp521,nistp521,nistp521,ky1024_nistp521 ]]
if add_subkey "$fp" encr 1y nistp521; then exit 1; fi
if add_subkey "$fp" encr 1y hybrid; then exit 1; fi
save_backup "$work/backup"
export_key "$work/out" daily
export_key "$work/out" ssh
grep -q '^ecdsa-sha2-nistp521 ' "$work/out/id.pub"
echo test > "$work/plain"
GNUPGHOME=$work/public/home
mkdir -p "$GNUPGHOME"
gpg --import "$work/out/public.asc"
gpg --require-pqc-encryption --trust-model always -r "$fp" -o "$work/msg" -e "$work/plain"
GNUPGHOME=$work/daily/home
mkdir -p "$GNUPGHOME"
gpg --import "$work/out/daily.asc"
gpg -d "$work/msg" | cmp - "$work/plain"
source tests/daily.sh
new_profile recovered
restore_backup "$generation"
gpg -d "$work/msg" | cmp - "$work/plain"
new_profile custom
if create_key "$uid" 2y 1y custom nistp384 hybrid none none; then exit 1; fi
[[ -z $(inventory) ]]
create_key "$uid" 2y 1y custom nistp384 nistp521 none nistp521
[[ $(curves) == nistp384,nistp521,nistp521 ]]
if add_subkey "$(primary)" encr 1y hybrid; then exit 1; fi
if gpg --require-pqc-encryption -r "$(primary)" -e -o "$work/forbidden" "$work/plain"; then exit 1; fi

source scripts/lib/storage.sh
mkdir "$work/transfer"
if (write_transition personal recovered "$fp" "$fp" "$work/transfer"); then exit 1; fi
next=$(primary)
write_transition personal custom "$fp" "$next" "$work/transfer" <<< TRANSITION
files=("$work"/transfer/transition.*/transition.txt)
statement=${files[0]}
for side in old new; do
    GNUPGHOME=$work/check-$side/home
    mkdir -p "$GNUPGHOME"
    gpg --import "${statement%/*}/$side.asc"
    gpg --verify "${statement%/*}/$side.sig" "$statement"
    if [[ $side == old ]]; then
        if gpg --verify "${statement%/*}/new.sig" "$statement"; then exit 1; fi
    fi
done

# The retired hybrid key must still be exportable with passphrase protection.
new_profile retired
head -c 30 /dev/urandom | base64 > "$work/test-pass"
credentials=(--passphrase-file "$work/test-pass")
create_key "$uid" 2y 1y personal
fp=$(primary)
enc=$(inventory | gawk '$2=="e"{print $1}')
gpg --require-pqc-encryption --trust-model always -r "$fp" -o "$work/history" -e "$work/plain"
revoke "$fp" "$enc" 3
if add_subkey "$fp" encr 1y hybrid; then exit 1; fi
gpg --export-secret-subkeys "$fp" >/dev/null
save_backup "$work/backup"
new_profile archive
restore_backup "$generation"
gpg -d "$work/history" | cmp - "$work/plain"
