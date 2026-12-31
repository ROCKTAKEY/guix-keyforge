# shellcheck shell=bash
# Invoked only from the throwaway VM's read-only fixture disk.
set -Eeuo pipefail
[[ $(cat /sys/class/dmi/id/product_name) == KeyforgeTest ]]
umask 077
exec >/dev/ttyS0 2>&1
echo "START ${phase:?}"
trap 'echo "FAIL at $LINENO"' ERR
cd /etc/keyforge/scripts
test -s ../README.md
test -s ../README.ja.md
for diagram in boot check drives keys profiles exports recovery rotation vm; do
    for lang in '' .ja; do
        file="diagrams/$diagram$lang.svg"
        grep -Fq "]($file)" "../README$lang.md"
        test -s "../$file"
    done
done
test ! -e /root/marker
touch /root/marker
cat /proc/swaps
ip -o addr show
ip route
lsblk -o PATH,TRAN,SERIAL,FSTYPE,MOUNTPOINTS
[[ $(wc -l < /proc/swaps) -eq 1 ]]
[[ -z $(ip -o addr show | gawk '$2!="lo"') ]]
[[ -z $(ip route) ]]
[[ -z $(lsblk -nr -o MOUNTPOINTS /dev/vda) ]]
disk() {
    local node path
    for node in /sys/block/sd*; do
        path=$(realpath "$node")
        while [[ $path != / ]]; do
            if [[ -f $path/idVendor && -f $path/serial && $(cat "$path/serial") == "$1" ]]; then
                echo "/dev/${node##*/}"
                return
            fi
            path=$(dirname "$path")
        done
    done
    return 1
}
vault=$(disk "$phase")
backup=$(disk backup)
transfer=$(disk transfer)
# Refuse any other disk even if the fixture is accidentally run elsewhere.
for dev in "$vault" "$backup" "$transfer"; do
    [[ $dev =~ ^/dev/sd[a-z]$ && $(lsblk -dnro SIZE -b "$dev") == 134217728 ]]
done
printf %s disposable-keyforge-test > /run/test-key
# Only the credential and cost settings below differ from the live workflow.
# Test inputs stay inside the VM. The CLI still uses the real cryptsetup.
cryptsetup() {
    case $1 in
        luksFormat)
            [[ $2 == --type && $3 == luks2 && $4 == --verify-passphrase ]]
            command cryptsetup luksFormat --type luks2 --batch-mode --pbkdf pbkdf2 \
                --pbkdf-force-iterations 1000 "${@:5}" /run/test-key ;;
        open)
            if [[ ${!#} == --key-file=- ]]; then
                command cryptsetup "$@" || return $?
                if [[ $3 == keyforge-*-backup ]]; then touch /run/backup-reused; fi
            else
                command cryptsetup "$@" --key-file /run/test-key
            fi ;;
        *) command cryptsetup "$@" ;;
    esac
}
initialize() {
    printf '%s\n' "$1" "$2" "$2" "ERASE $1" | bash initialize-storage.sh
}
format_usb() {
    initialize "$1" "$2"
    command cryptsetup isLuks --type luks2 "$2"
    [[ $(blkid -p -s LABEL -o value "$2") == "kf-$1" ]]
    if compgen -G "/dev/mapper/keyforge-*" >/dev/null; then false; fi
}
# Feed the ordinary script questions by heredoc, but give pinentry an
# independent real terminal. Never substitute gpg or its pinentry mode.
tty() { command tty </dev/ttyS1; }
export -f cryptsetup tty
GPG_TTY=$(tty)
export GPG_TTY
source lib/agent.sh
if initialize vault /dev/vda; then false; fi
if [[ $phase == original ]]; then
    if initialize vault "$(disk boot)"; then false; fi
    [[ $(blkid -p -s TYPE -o value "${backup}1") == vfat ]]
    if initialize backup "${backup}1"; then false; fi
    mount "${backup}1" /mnt
    if initialize backup "$backup"; then false; fi
    umount /mnt
fi
before=$(sha256sum "$vault")
if printf '%s\n' vault "$vault" "$vault" CANCEL | bash initialize-storage.sh; then false; fi
[[ $before == "$(sha256sum "$vault")" ]]
format_usb vault "$vault"
uuid=$(cryptsetup luksUUID "$vault")
if initialize transfer "$vault"; then false; fi
[[ $uuid == "$(cryptsetup luksUUID "$vault")" ]]
if [[ $phase == original ]]; then
    echo wrong > /run/wrong
    if command cryptsetup open --test-passphrase --key-file /run/wrong "$vault"; then false; fi
    if bash create-key.sh <<< CANCEL; then false; fi
    format_usb backup "$backup"
    format_usb transfer "$transfer"
    # Interrupt the actual menu while another console is inside the vault.
    # Keep stdin open so the menu waits at Action instead of seeing EOF.
    mkfifo /run/actions
    exec 8<>/run/actions
    printf '%s\n' lsblk list "$vault" >&8
    (
        for _ in {1..600}; do grep -q '^vault: [^ ]* [0-9a-f]' /run/interrupted && break; sleep .1; done
        paths=(/run/keyforge.*/vault)
        cd "${paths[0]}"
        kill -INT "$(cat /run/menu.pid)"
        printf '%s\n' list quit >&8
        for _ in {1..300}; do grep -q 'DO NOT UNPLUG' /run/interrupted && break; sleep .1; done
        kill -INT "$(cat /run/menu.pid)"
        cd /
    ) &
    holder=$!
    result=0
    bash -c 'echo $$ >/run/menu.pid; exec bash menu.sh' <&8 >/run/interrupted 2>&1 || result=$?
    exec 8>&-
    cat /run/interrupted
    [[ $result == 0 ]]
    grep -q "^Using open vault:" /run/interrupted
    if grep -q 'Unknown action' /run/interrupted; then false; fi
    wait "$holder"
    grep -q 'DO NOT UNPLUG' /run/interrupted
    if compgen -G '/dev/mapper/keyforge-*' || compgen -G '/run/keyforge.*'; then false; fi
    udevadm settle
    # Abort at the preset prompt, then use the exact same name.
    if printf "%s\n" "$vault" personal-2026 "" | bash create-key.sh; then false; fi
    # The host cancels the first live pinentry request with Ctrl+D.
    if printf '%s\n' "$vault" personal-2026 personal 'Test <vm@example.invalid>' 0 3y |
        bash create-key.sh; then false; fi
    udevadm settle
    cryptsetup open "$vault" checkcancel
    mount /dev/mapper/checkcancel /mnt
    [[ ! -e /mnt/keys/personal-2026 ]]
    umount /mnt
    cryptsetup close checkcancel
    udevadm settle
    bash create-key.sh <<ANSWERS
$vault
personal-2026
personal
Test <vm@example.invalid>
0
3y
$backup
daily
$transfer
ANSWERS
else
    # Advance the restored guest too, before importing future-dated signatures.
    date -u -s "+3 years 2 days" >/dev/null
    cryptsetup open "$backup" saved
    mount /dev/mapper/saved /mnt
    sets=(/mnt/all-*)
    [[ ${#sets[@]} == 1 ]]
    name=$(basename "${sets[0]}")
    [[ -d /mnt/$name/guix-2030 ]]
    [[ ! -e /mnt/$name/menu-cancel ]]
    entries=(/mnt/"$name"/personal-2026/*)
    [[ ${#entries[@]} == 1 ]]
    umount /mnt
    cryptsetup close saved
    udevadm settle
    bash restore-key.sh <<ANSWERS
$backup
$name
2
$vault
recovered
ANSWERS
fi
if compgen -G "/dev/mapper/keyforge-*" >/dev/null; then false; fi
cryptsetup open "$transfer" daily
mount /dev/mapper/daily /mnt
if [[ $phase == original ]]; then
    export GNUPGHOME=/run/daily
    mkdir "$GNUPGHOME"
    gpg --import /mnt/export.*/daily.asc
    echo example > /mnt/plain
    gpg -o /mnt/sig -b /mnt/plain
    gpg --require-pqc-encryption --trust-model always -r vm@example.invalid -o /mnt/cipher -e /mnt/plain
    source lib/gpg.sh
    gpgconf --kill all
else
    cryptsetup open "$vault" restored
    mkdir /run/restored
    mount /dev/mapper/restored /run/restored
    [[ ! -e /run/restored/keys/guix-2030 ]]
    export GNUPGHOME=/run/restored/keys/recovered/gnupg
    source lib/gpg.sh
    inventory | grep ' e + .* revoked$'
    gpg --verify /mnt/sig /mnt/plain
    gpg -d /mnt/cipher | cmp - /mnt/plain
    gpgconf --kill all
    umount /run/restored
    cryptsetup close restored
fi
umount /mnt
cryptsetup close daily
if [[ $phase == original ]]; then
    date -u -s "+3 years 2 days" >/dev/null
    update() {
        printf '%s\n' "$vault" 2 "${@:2}" "$backup" skip | bash "$1"
        udevadm settle
    }
    # Give two different primary keys the same UID before selecting the old one.
    printf '%s\n' "$vault" guix-2030 guix 'Test <vm@example.invalid>' \
        '' '' "$backup" skip | bash create-key.sh
    udevadm settle
    update renew-key.sh 2 3y
    update add-subkey.sh nistp521 auth 3y
    update revoke-subkey.sh 3 3 REVOKE
    # The second operation needs neither a device path nor another unlock.
    bash menu.sh <<ANSWERS | tee /run/menu-test
list
$vault
list
create
menu-cancel

all
$backup
backups
eject
backup
send
public
$transfer
eject
transfer
list
quit
ANSWERS
    grep -q '^Removed empty profile: menu-cancel$' /run/menu-test
    [[ $(grep -c '^Using open vault:' /run/menu-test) == 5 ]]
    grep -q '^Published .*all-' /run/menu-test
    grep -q '^Closed backup. Safe to unplug.' /run/menu-test
    grep -q '^Closed transfer. Safe to unplug.' /run/menu-test
    grep -q '^Saved in export.*<profile>/' /run/menu-test
    grep -q '^Verified set:' /run/menu-test
    [[ -f /run/backup-reused ]]
    if compgen -G '/run/keyforge.*'; then false; fi
fi
if compgen -G "/dev/mapper/keyforge-*" >/dev/null; then false; fi
if grep -rFaql -e disposable-keyforge-test -e "BEGIN PGP PRIVATE KEY" -e "BEGIN PGP PUBLIC KEY" /var/log; then false; fi
sync
echo PASS
