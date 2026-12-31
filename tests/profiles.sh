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
source scripts/lib/input.sh
source scripts/lib/profiles.sh
mkdir "$work/vault" "$work/backup"
# Cancelling before key generation must not reserve the name or break --all.
new_profile cancelled
list_profiles
[[ ${#profiles[@]} == 0 ]]
new_profile cancelled
gpg --with-subkey-fingerprint --list-secret-keys
gpgconf --kill all
list_profiles
[[ ${#profiles[@]} == 0 ]]
new_profile cancelled
touch "$GNUPGHOME/.unknown"
if (new_profile cancelled); then exit 1; fi
rm "$GNUPGHOME/.unknown"
mkdir "$GNUPGHOME/private-keys-v1.d"
if (new_profile cancelled); then exit 1; fi
rmdir "$GNUPGHOME/private-keys-v1.d"
mkdir "$work/vault/keys/incomplete"
new_profile incomplete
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
# A keybox containing only public certificates must also remain reserved.
cp "$GNUPGHOME/pubring.kbx" "$work/vault/keys/cancelled/gnupg/pubring.kbx"
if (new_profile cancelled); then exit 1; fi
mv "$work/vault/keys/cancelled" "$work/public-only"
use_profile legacy
[[ $(inventory) == "$before" ]]
ln -s "$work/vault" "$work/vault/keys/link"
if (new_profile link); then exit 1; fi
if (use_profile link); then exit 1; fi
rm "$work/vault/keys/link"

source scripts/lib/storage.sh
save_all "$work/backup"
sets=("$work"/backup/all-*)
[[ ${#sets[@]} == 1 ]]
setdir=${sets[0]}
generation=$(choose_generation "$work/backup" "${setdir##*/}" <<< 2)
verify_backup "${generation:?}" "$new"
# Even a complete, internally consistent backup must match its directory.
if (verify_backup "$generation" "$old"); then exit 1; fi
new_profile recovered
restore_backup "$generation"
[[ $(primary) == "$new" ]]
[[ $(inventory | wc -l) == 5 ]]
if (choose_generation "$work/backup" "${setdir##*/}" <<< ../legacy); then exit 1; fi
if (choose_generation "$work/backup" "${setdir##*/}" <<< absent); then exit 1; fi
if generation_name 'DEAD-20260101T120000Z-abcdefgh'; then exit 1; fi
generation_name "$(printf '%064d' 1)-20260101T120000Z-abcdefgh"
use_profile legacy
save_backup "$work/backup"
generation=$(choose_generation "$work/backup" "${generation##*/}")
[[ $(head -1 "$generation/inventory") == "$old "* ]]
rm "$GNUPGHOME/openpgp-revocs.d/$old.rev"
if bash -euo pipefail -c '
    work=$1
    source scripts/lib/gpg.sh
    source scripts/lib/profiles.sh
    source scripts/lib/storage.sh
    save_all "$work/backup"
' _ "$work"; then exit 1; fi
sets=("$work"/backup/all-*)
[[ ${#sets[@]} == 1 ]]

new_profile work
create_key "$uid" 0 1y rsa4096
gpg --with-colons -K | gawk -F: '$1=="sec" || $1=="ssb" {if ($3!=4096 || $4!=1) exit 1; n++} END{if(n!=4) exit 1}'

# Older RSA vaults must remain recoverable after the preset changes.
new_profile previous
gpg --quick-generate-key "$uid" rsa3072 cert 0
previous=$(primary)
for use in sign auth encr; do gpg --quick-add-key "$previous" rsa3072 "$use" 1y; done
save_backup "$work/backup"
new_profile restored
restore_backup "$generation"
[[ $(primary) == "$previous" ]]

# Only a profile reserved by this operation may be pruned on exit.
new_profile interrupted
pending_profile=$GNUPGHOME
mkdir "$GNUPGHOME/private-keys-v1.d"
gpg --list-secret-keys
finish_profile
[[ ! -e $work/vault/keys/interrupted ]]
use_profile restored
pending_profile=$GNUPGHOME
finish_profile
[[ $(primary) == "$previous" ]]
new_profile partial
pending_profile=$GNUPGHOME
mkdir "$GNUPGHOME/private-keys-v1.d"
touch "$GNUPGHOME/private-keys-v1.d/partial.key"
finish_profile
[[ -f $GNUPGHOME/private-keys-v1.d/partial.key ]]
