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
echo disposable-keyforge-test > /run/test-key
format_usb() {
    cryptsetup luksFormat --batch-mode --pbkdf pbkdf2 --pbkdf-force-iterations 1000 "$1" /run/test-key
    command cryptsetup open "$1" init --key-file /run/test-key
    mkfs.ext4 -q /dev/mapper/init
    udevadm settle
    cryptsetup close init
    udevadm settle
}
echo "$vault $backup $transfer"
format_usb "$vault"
# Only these prompt adapters are test-specific. All filesystem operations are real.
cryptsetup() {
    if [[ $1 == open ]]; then
        command cryptsetup "$@" --key-file /run/test-key
    else
        command cryptsetup "$@"
    fi
}
gpg() { command gpg --batch --pinentry-mode loopback --passphrase '' "$@"; }
tty() { echo /dev/tty1; }
export -f cryptsetup gpg tty
if [[ $phase == original ]]; then
    echo wrong > /run/wrong
    if command cryptsetup open --test-passphrase --key-file /run/wrong "$vault"; then false; fi
    if bash create-key.sh <<< "$vault"$'\n'CANCEL; then false; fi
    format_usb "$backup"
    format_usb "$transfer"
    bash create-key.sh <<ANSWERS
$vault
$vault
personal-2026
curve25519
Test <vm@example.invalid>
0
3y
$backup
$backup
daily
$transfer
$transfer
ANSWERS
else
    # Advance the restored guest too, before importing future-dated signatures.
    future=$(date -d '+3 years 2 days' +%s)
    export future
    gpg() { command gpg --batch --faked-system-time "$future" --pinentry-mode loopback --passphrase '' "$@"; }
    export -f gpg
    cryptsetup open "$backup" saved
    mount /dev/mapper/saved /mnt
    sets=(/mnt/all-*)
    [[ ${#sets[@]} == 1 ]]
    name=$(basename "${sets[0]}")
    [[ -d /mnt/$name/personal-2030 ]]
    entries=(/mnt/"$name"/personal-2026/*)
    [[ ${#entries[@]} == 1 ]]
    entry=$(basename "${entries[0]}")
    umount /mnt
    cryptsetup close saved
    udevadm settle
    bash restore-key.sh <<ANSWERS
$backup
$backup
$name
personal-2026
${entry%%-*}
$vault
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
    gpg --trust-model always -r vm@example.invalid -o /mnt/cipher -e /mnt/plain
    source lib/gpg.sh
    fp=$(primary)
    sign=$(inventory | gawk '$2=="s"{print $1}')
    enc=$(inventory | gawk '$2=="e"{print $1}')
    gpgconf --kill all
    future=$(date -d '+3 years 2 days' +%s)
else
    cryptsetup open "$vault" restored
    mkdir /run/restored
    mount /dev/mapper/restored /run/restored
    [[ ! -e /run/restored/keys/personal-2030 ]]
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
    export future
    gpg() { command gpg --batch --faked-system-time "$future" --pinentry-mode loopback --passphrase '' "$@"; }
    export -f gpg
    update() {
        printf '%s\n' "$vault" "$vault" personal-2026 "$fp" "${@:2}" "$backup" "$backup" skip | bash "$1"
        udevadm settle
    }
    # Give two different primary keys the same UID before selecting the old one.
    printf '%s\n' "$vault" "$vault" personal-2030 ed25519 'Test <vm@example.invalid>' \
        0 3y "$backup" "$backup" skip | bash create-key.sh
    udevadm settle
    update renew-key.sh "$sign" 3y
    update add-subkey.sh curve25519 encr 3y
    update revoke-subkey.sh "$enc" 3 REVOKE
    printf '%s\n' "$vault" "$vault" "$backup" "$backup" ALL | bash backup-key.sh --all
fi
if compgen -G "/dev/mapper/keyforge-*" >/dev/null; then false; fi
if grep -rFaql -e disposable-keyforge-test -e "BEGIN PGP PRIVATE KEY" -e "BEGIN PGP PUBLIC KEY" /var/log; then false; fi
sync
echo PASS
