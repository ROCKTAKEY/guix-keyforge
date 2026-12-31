#!/usr/bin/env bash
# Empty -> protected. Never pass a real passphrase through this test.
set -euo pipefail
export GNUPGHOME
GNUPGHOME=$(mktemp -d /dev/shm/kf.XXXXXXXX)
trap 'gpgconf --kill all; rm -rf "$GNUPGHOME"' EXIT
gpg() {
    if [[ -n ${simulation:-} ]]; then
        "$simulation" "$@"
    else
        command gpg --batch --pinentry-mode loopback "$@"
    fi
}
gpg --passphrase '' --quick-gen-key Test ed25519 sign 1y
fp=$(gpg --with-colons -K | gawk -F: '$1=="fpr" {print $10}')
head -c 24 /dev/urandom | base64 > "$GNUPGHOME/test-input"
gpg --passphrase-file "$GNUPGHOME/test-input" --change-passphrase "$fp"
gpgconf --kill all
if echo test | gpg --passphrase '' -b >/dev/null; then exit 1; fi
echo test | gpg --passphrase-file "$GNUPGHOME/test-input" -b >/dev/null

# A rejected export must be discarded. Only retry that command, using
# disposable input files in place of the live pinentry dialogue.
source scripts/lib/gpg.sh
frontend='test'
gpgconf --kill all
printf '%s\n' wrong > "$GNUPGHOME/wrong"
simulation=incorrect_then_correct
incorrect_then_correct() {
    local input=$GNUPGHOME/test-input
    if [[ ! -f $GNUPGHOME/first ]]; then
        touch "$GNUPGHOME/first"
        input=$GNUPGHOME/wrong
    elif [[ ! -f $GNUPGHOME/second ]]; then
        touch "$GNUPGHOME/second"
    else
        exit 2
    fi
    command gpg --batch --pinentry-mode loopback --passphrase-file "$input" "$@"
}
protected_gpg "$GNUPGHOME/export" "" --export-secret-keys "$fp"
[[ -f $GNUPGHOME/second ]]
command gpg --list-packets "$GNUPGHOME/export" | grep 'secret key packet'
rm "$GNUPGHOME/first" "$GNUPGHOME/second"
gpgconf --kill all
protected_gpg "$GNUPGHOME/sig" "" -b "$GNUPGHOME/test-input"
[[ -f $GNUPGHOME/second ]]
command gpg --verify "$GNUPGHOME/sig" "$GNUPGHOME/test-input"
# Never retry cancellation, leave a partial file, or replay a changed key.
simulation=simulate_cancel
simulate_cancel() {
    [[ ! -e $GNUPGHOME/called ]] || exit 2
    touch "$GNUPGHOME/called"
    printf 'partial'
    echo '[GNUPG:] FAILURE sign 67108963' >&3
    return 1
}
if protected_gpg "$GNUPGHOME/failed" "" -b; then exit 1; else [[ $? == 1 ]]; fi
[[ ! -e $GNUPGHOME/failed ]]
if compgen -G "$GNUPGHOME/failed.pending.*"; then exit 1; fi
simulation=partial_edit
partial_edit() {
    [[ ! -e $GNUPGHOME/private-keys-v1.d/extra.key ]] || exit 2
    touch "$GNUPGHOME/private-keys-v1.d/extra.key"
    echo '[GNUPG:] ERROR key_generate 67108875' >&3
    return 1
}
if protected_gpg "" "" --quick-add-key; then exit 1; else [[ $? == 1 ]]; fi
