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
