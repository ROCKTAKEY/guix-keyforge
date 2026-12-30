# shellcheck shell=bash
# One primary per profile. Preserve expired and revoked subkeys in the inventory.
inventory() {
    gpg --with-colons --list-secret-keys | gawk -F: '
      $1=="sec" || $1=="ssb" {use=substr($12,1,1); expiry=$7; secret=$15; state=$2; next}
      $1=="fpr" {print $10,use,secret,expiry+0,(state=="r"?"revoked":"-")}'
}

primary() {
    gpg --with-colons --list-secret-keys | gawk -F: '
      $1=="sec" {want=1; n++}
      want && $1=="fpr" {fp=$10; want=0}
      END {if (n!=1 || !fp) exit 1; print fp}'
}

# Map each purpose independently so future suites can mix algorithms.
algorithm() {
    local preset=$1
    if [[ $preset == ed25519 ]]; then preset=curve25519; fi
    case "$preset/$2" in
        curve25519/cert|curve25519/sign|curve25519/auth) echo ed25519 ;;
        curve25519/encr) echo cv25519 ;;
        rsa4096/cert|rsa4096/sign|rsa4096/auth|rsa4096/encr) echo rsa4096 ;;
        *) echo "Unknown preset or purpose." >&2; return 1 ;;
    esac
}

add_subkey() {
    local algo
    [[ $2 != cert ]] || return 1
    algo=$(algorithm "${4:-curve25519}" "$2") || return 1
    gpg --quick-add-key "$1" "$algo" "$2" "$3"
}

create_key() {
    local key use algo suite=${4:-curve25519}
    algo=$(algorithm "$suite" cert) || return 1
    [[ -z $(inventory) ]] || return 1
    gpg --quick-generate-key "$1" "$algo" cert "$2"
    key=$(primary)
    for use in sign auth encr; do add_subkey "$key" "$use" "$3" "$suite"; done
}

export_key() {
    local key
    key=$(primary)
    case $2 in
        public|daily)
            gpg --armor --output "$1/public.asc" --export "$key"
            if [[ $2 == daily ]]; then
                gpg --armor --output "$1/daily.asc" --export-secret-subkeys "$key"
            fi ;;
        ssh) gpg --export-ssh-key "$key" > "$1/id.pub" ;;
        *) return 1 ;;
    esac
}

check_backup() (
    cd "$1" || exit
    sha256sum inventory public.gpg secret.gpg revoke.rev | cmp - SHA256SUMS
)

restore_backup() {
    local key
    check_backup "$1"
    gpg --import-options restore --import "$1/secret.gpg"
    key=$(primary)
    inventory | cmp - "$1/inventory"
    mkdir -p "$GNUPGHOME/openpgp-revocs.d"
    cp "$1/revoke.rev" "$GNUPGHOME/openpgp-revocs.d/$key.rev"
}

verify_backup() (
    local tmp key
    tmp=$(mktemp -d "${work:?}/tmp.XXXXXXXX")
    export GNUPGHOME=$tmp/home
    mkdir "$GNUPGHOME"
    restore_backup "$1"
    key=$(primary)
    if [[ $# -gt 1 && $key != "$2" ]]; then
        echo "Backup fingerprint mismatch." >&2
        exit 1
    fi
    echo "Restored $key"
    # Expired or revoked keys must still be recoverable for historical decryption.
    if gpg --with-colons --list-keys | gawk -F: '$1=="pub" && $12~/S/ && $12~/E/ {ok=1} END{exit !ok}'; then
        echo keyforge > "$tmp/plain"
        gpg --trust-model always -u "$key" -r "$key" -o "$tmp/message" -se "$tmp/plain"
        gpg -d "$tmp/message" | cmp - "$tmp/plain"
    else
        echo "No active signing/encryption pair. Round trip skipped." >&2
    fi
    gpgconf --kill all
    # Apply revocation only to the disposable public keyring.
    tmp=$(mktemp -d "${work:?}/tmp.XXXXXXXX")
    export GNUPGHOME=$tmp/home
    mkdir "$GNUPGHOME"
    gpg --import "$1/public.gpg"
    sed 's/^:-----BEGIN/-----BEGIN/' "$1/revoke.rev" | gpg --import
    gpg --with-colons --list-keys "$key" | grep '^pub:r:' >/dev/null
    gpgconf --kill all
)

save_backup() {
    local key stage
    key=$(primary)
    stage=$(mktemp -d "$1/.pending.XXXXXXXX")
    inventory > "$stage/inventory"
    gawk '$3!="+" {exit 1}' "$stage/inventory"
    gpg -o "$stage/public.gpg" --export "$key"
    gpg -o "$stage/secret.gpg" --export-options backup --export-secret-keys "$key"
    cp "$GNUPGHOME/openpgp-revocs.d/$key.rev" "$stage/revoke.rev"
    (cd "$stage" || exit; sha256sum inventory public.gpg secret.gpg revoke.rev > SHA256SUMS)
    verify_backup "$stage"
    generation="$1/$key-$(date -u +%Y%m%dT%H%M%SZ)-${stage##*.}"
    mv -T "$stage" "$generation"
    echo "Verified ${generation##*/}"
}

subkey_index() {
    inventory | gawk -v fp="$1" 'NR>1 && $1==fp && $5!="revoked" {print NR-1; found=1}
        END {if (!found) exit 1}'
}

renew() {
    local key=$1 expiry=$2 target
    shift 2
    if [[ $# == 1 && $1 == "$key" ]]; then
        gpg --quick-set-expire "$key" "$expiry"
    else
        (( $# > 0 ))
        for target; do subkey_index "$target" >/dev/null; done
        gpg --quick-set-expire "$key" "$expiry" "$@"
    fi
}

revoke() {
    local index
    index=$(subkey_index "$2")
    [[ $3 =~ ^[0123]$ ]]
    # GnuPG has no --quick-revoke-subkey. Only feed the edit dialogue, never PINs.
    printf 'key %s\nrevkey\ny\n%s\n\ny\nsave\n' "$index" "$3" |
        gpg --batch --command-fd 0 --edit-key "$1"
    inventory | grep "^$2 .* revoked$" >/dev/null
}
