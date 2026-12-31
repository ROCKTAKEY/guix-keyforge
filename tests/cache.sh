#!/usr/bin/env bash
# Run two actions with a real agent and a disposable protected signing key.
# Replace device access and shorten only the menu's idle timer.
set -euo pipefail
umask 077
fixture=$(mktemp -d /dev/shm/kf.XXXXXXXX)
export fixture
finish() {
    for home in "$fixture"/session/{vault/keys/test/gnupg,tmp.*/home}; do
        if [[ -d $home ]]; then gpgconf --homedir "$home" --kill all || :; fi
    done
    rm -rf "$fixture"
}
trap finish EXIT
mkdir "$fixture/lib"
for file in agent gpg input session pinentry menu-agent; do
    ln -s "$PWD/scripts/lib/$file.sh" "$fixture/lib/$file.sh"
done
sed 's/read -e -r -t 1800 /read -e -r -t 1 /' scripts/menu.sh > "$fixture/menu.sh"
cp scripts/lib/storage.sh "$fixture/lib/storage.sh"
cat >> "$fixture/lib/storage.sh" <<'MOCK'
start_session() {
    work=$fixture/session
    mappings=()
    mkdir "$work/backup"
    echo "fake uuid" > "$work/backup.device"
    trap cleanup EXIT
}
open_volume() { :; }
mountpoint() { return 1; }
cryptsetup() { exit 2; }
close_volumes() {
    # Check before detaching the vault. An agent must not outlive the menu.
    if gpg-connect-agent --no-autostart 'GETINFO pid' /bye 2>/dev/null | grep -q '^D '; then
        return 1
    fi
    mv "$work/vault" "$fixture/closed"
}
MOCK
cat > "$fixture/lib/profiles.sh" <<'MOCK'
list_profiles() {
    if [[ ! -e $fixture/first ]]; then
        gpg --batch --pinentry-mode loopback --passphrase-file "$fixture/input" -b -o "$fixture/first" "$fixture/plain"
        pid=$(gpg-connect-agent --no-autostart 'GETINFO pid' /bye | sed -n 's/^D //p')
        tr '\0' ' ' < "/proc/$pid/cmdline" | grep -q -- '--default-cache-ttl 1800 --max-cache-ttl 1800 '
        # The same key in an independent verification home must still prompt.
        (
            export GNUPGHOME=$work/tmp.test/home
            mkdir -p "$GNUPGHOME"
            cp -r "$work/vault/keys/test/gnupg"/{pubring.kbx,private-keys-v1.d} "$GNUPGHOME/"
            if gpg --batch --pinentry-mode error -b -o /dev/null "$fixture/plain"; then exit 1; fi
            gpg-connect-agent --no-autostart 'GETINFO pid' /bye | grep -q '^D '
        )
    else
        [[ ! -e $work/tmp.test ]]
        gpg --no-autostart --batch --pinentry-mode error -b -o "$fixture/second" "$fixture/plain"
        gpg --verify "$fixture/second" "$fixture/plain"
    fi
}
MOCK
export GNUPGHOME=$fixture/session/vault/keys/test/gnupg
mkdir -p "$GNUPGHOME"
head -c 24 /dev/urandom | base64 > "$fixture/input"
echo example > "$fixture/plain"
gpg --batch --pinentry-mode loopback --passphrase-file "$fixture/input" --quick-gen-key Test ed25519 sign 1y
gpgconf --kill all

for end in quit timeout; do
    mkfifo "$fixture/$end"
    exec 8<>"$fixture/$end"
    printf 'list\neject\nbackup\nlist\n' >&8
    if [[ $end == quit ]]; then echo quit >&8; fi
    timeout 20 bash "$fixture/menu.sh" <&8 > "$fixture/output"
    exec 8>&-
    grep -q '^Closed backup. Safe to unplug.' "$fixture/output"
    grep -q '^Closing drives' "$fixture/output"
    if grep -q "Action cancelled or failed" "$fixture/output"; then exit 1; fi
    [[ -s $fixture/first && -s $fixture/second && -d $fixture/closed ]]
    rm "$fixture/first" "$fixture/second"
    mkdir "$fixture/session"
    mv "$fixture/closed" "$fixture/session/vault"
done
