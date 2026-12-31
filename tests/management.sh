#!/usr/bin/env bash
set -euo pipefail
source scripts/lib/input.sh
source scripts/lib/storage.sh
source scripts/lib/profiles.sh
work=$(mktemp -d /dev/shm/kf.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{backup,vault/keys/empty,vault/keys/key/gnupg,transfer}
touch "$work/vault/keys/key/gnupg/material"
stop_agent() { :; }
manage_profile <<< $'remove\nempty\nDELETE empty'
[[ ! -d $work/vault/keys/empty ]]
manage_profile <<< $'remove\nkey\nMOVE key'
[[ -f $work/vault/retired/key/gnupg/material ]]
manage_profile <<< $'recover\nkey\nMOVE key'
[[ -f $work/vault/keys/key/gnupg/material ]]

complete=all-20270101T010101Z-ABCDEFGH
mkdir "$work/backup"/{"$complete",.pending.12345678,.pending.invalid}
ln -s "$work/vault" "$work/backup/.pending.abcdefgh"
touch "$work/backup/.pending.12345678/secret.gpg"
list_backups > "$work/list"
grep -q "Published.*$complete" "$work/list"
grep -q 'Unfinished.*12345678' "$work/list"
[[ ${#pending[@]} == 1 ]]
discard_pending <<< ''
if (discard_pending <<< $'2\nNO'); then exit 1; fi
[[ -f $work/backup/.pending.12345678/secret.gpg ]]
discard_pending <<< $'2\nDELETE pending'
[[ ! -d $work/backup/.pending.12345678 && -d $work/backup/$complete ]]
[[ -L $work/backup/.pending.abcdefgh && -d $work/backup/.pending.invalid ]]

# Load the real session with device and session creation stubbed out.
(
    mkdir "$work/lib"
    cp scripts/lib/*.sh "$work/lib"
    : > "$work/lib/agent.sh"
    echo 'start_session() { :; }' >> "$work/lib/storage.sh"
    cat > "$work/menu.sh" <<'MOCK'
        set -e
        work=$1
        source "$1/lib/session.sh"
        open_volume() { :; }
        list_profiles() { profiles=(one two); }
        use_profile() { :; }
        export_key() {
            touch "$1/public.asc"
            if [[ $2 == daily ]]; then touch "$1/daily.asc"; fi
            [[ $2 != public ]]
        }
        export_all <<< daily
        test -f "$work"/transfer/export.*/one/daily.asc
        test -f "$work"/transfer/export.*/two/public.asc
        export_all <<< public
MOCK
    if bash "$work/menu.sh" "$work"; then exit 1; fi
    test -f "$work"/transfer/export.*/two/daily.asc
    if compgen -G "$work/transfer/.export.*"; then exit 1; fi
)
