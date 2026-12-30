#!/usr/bin/env bash
set -euo pipefail
umask 077
work=$(mktemp -d /dev/shm/kf.XXXXXXXX)
finish() {
    for h in "$work"/{vault/gnupg,vault/keys/*/gnupg,tmp.*/home}; do
        if [[ -d $h && ! -L $h ]]; then gpgconf --homedir "$h" --kill all; fi
    done
    rm -rf "$work"
}
trap finish EXIT
gpg() { command gpg --batch --pinentry-mode loopback --passphrase '' "$@"; }
source scripts/lib/gpg.sh
source scripts/lib/profiles.sh
mkdir "$work/vault" "$work/backup"
uid='Shared <same@example.invalid>'
export GNUPGHOME=$work/vault/gnupg
mkdir "$GNUPGHOME"
create_key "$uid" 0 3y
curves() {
    gpg --with-colons -K | gawk -F: '$1=="sec" || $1=="ssb" {print $17}' | paste -sd,
}
[[ $(curves) == ed25519,ed25519,ed25519,cv25519 ]]
old=$(primary)
before=$(inventory)
new_profile personal-2030
create_key "$uid" 0 3y ed25519
new=$(primary)
[[ $(curves) == ed25519,ed25519,ed25519,cv25519 ]]
[[ $old != "$new" ]]
for bad in '' legacy ../other .hidden /tmp other/child personal-2030; do
    if (new_profile "$bad"); then exit 1; fi
done
list_profiles
[[ ${#profiles[@]} == 2 ]]
use_profile personal-2030
[[ $(primary) == "$new" ]]
add_subkey "$new" sign 1y
mkdir "$work/export"
export_key "$work/export" public
exported=$(gpg --with-colons --show-keys "$work/export/public.asc" |
    gawk -F: '$1=="pub"{want=1} want && $1=="fpr"{print $10;want=0}')
[[ $exported == "$new" ]]
use_profile legacy
[[ $(inventory) == "$before" ]]
ln -s "$work/vault" "$work/vault/keys/link"
if (use_profile link); then exit 1; fi
rm "$work/vault/keys/link"


new_profile work
create_key "$uid" 0 1y rsa4096
gpg --with-colons -K | gawk -F: '$1=="sec" || $1=="ssb" {if ($3!=4096 || $4!=1) exit 1; n++} END{if(n!=4) exit 1}'
