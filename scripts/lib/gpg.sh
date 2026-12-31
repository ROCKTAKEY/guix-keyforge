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
    case $2 in cert|sign|auth|encr) ;; *) return 1 ;; esac
    case "$preset/$2" in
        curve25519/encr) echo cv25519 ;;
        curve25519/*) echo ed25519 ;;
        nistp384/*|nistp521/*|rsa4096/*) echo "$preset" ;;
        hybrid/encr) echo ky1024_nistp521 ;;
        *) echo "Unknown algorithm or purpose." >&2; return 1 ;;
    esac
}

# Include expired and revoked E keys: renewal must never enable a fallback.
encryption_kind() {
    gpg --with-colons --list-keys "$1" | gawk -F: '
        $1=="sub" && $12~/e/ {if ($4==8) pq=1; else classic=1}
        END {if (pq && classic) exit 1; if (pq) print "hybrid"; else if (classic) print "classic"}'
}

# GnuPG reports the source in the upper bits of a libgpg-error code.
# Retry only GPG_ERR_BAD_PASSPHRASE (11), never cancellation or I/O errors.
bad_passphrase() {
    gawk '
        $1=="[GNUPG:]" && $2=="BAD_PASSPHRASE" {bad=1}
        $1=="[GNUPG:]" && ($2=="ERROR" || $2=="FAILURE") && $3!="gpg-exit" {
            if ($4~/^[0-9]+$/ && $4%65536==11) bad=1
            else other=1
        }
        END {exit !(bad && !other)}' <<< "$1"
}

# A retry must not apply a partial key edit twice. Include private key files
# because changing a passphrase need not change the public inventory.
key_state() (
    shopt -s nullglob
    stat -c '%n %i %s %y %z' "$GNUPGHOME"/pubring.kbx "$GNUPGHOME"/private-keys-v1.d/*.key
)

# Capture only machine status. Key data goes straight to a fresh output file.
# A failed export may include some, but not all, secret subkeys.
protected_gpg() (
    local dest=$1 commands=$2 tmp=/dev/null before='' status rc
    shift 2
    if [[ $dest ]]; then
        [[ ! -e $dest && ! -L $dest ]] || exit 1
        tmp=$(mktemp "$dest.pending.XXXXXXXX") || exit 1
        trap 'rm -f -- "$tmp"' EXIT
        set -- --output - "$@"
    else
        before=$(key_state) || exit 1
    fi
    while :; do
        rc=0
        status=$(gpg --status-fd 3 "$@" 3>&1 >"$tmp" 4<<< "$commands") || rc=$?
        if ! bad_passphrase "$status"; then
            (( rc == 0 )) || exit "$rc"
            [[ $status != *'[GNUPG:] ERROR '* && $status != *'[GNUPG:] FAILURE '* ]] || exit 1
            if [[ $dest ]]; then
                [[ -s $tmp ]] || exit 1
                mv -T "$tmp" "$dest" || exit 1
            fi
            exit 0
        fi
        [[ -n ${frontend:-} ]] || exit 1
        if [[ ! $dest && $(key_state) != "$before" ]]; then
            echo 'Key files changed. Check the key before retrying.' >&2
            exit 1
        fi
        echo 'Incorrect passphrase. Try again in pinentry (Ctrl+C to cancel).' >&2
    done
)

add_subkey() {
    local algo kind
    [[ $2 != cert ]] || return 1
    algo=$(algorithm "${4:-curve25519}" "$2") || return 1
    if [[ $2 == encr ]]; then
        kind=$(encryption_kind "$1") || return 1
        # GnuPG 2.5.21 cannot export two ML-KEM-1024 secret subkeys.
        if [[ $kind == hybrid ||
              $kind == classic && $algo == ky1024_nistp521 ]]; then
            echo "Hybrid encryption requires a separate primary per generation." >&2
            return 1
        fi
    fi
    protected_gpg "" "" --quick-add-key "$1" "$algo" "$2" "$3"
}

create_key() {
    local key use algo suite=${4:-curve25519} i
    local -a uses=(cert sign auth encr) choices
    case $suite in
        guix) choices=(rsa4096 rsa4096 none none) ;;
        personal) choices=(nistp521 nistp521 nistp521 hybrid) ;;
        custom) [[ $# == 8 ]] || return 1; choices=("${@:5}") ;;
        *) choices=("$suite" "$suite" "$suite" "$suite") ;;
    esac
    # Validate the complete selection before creating any key material.
    for i in "${!uses[@]}"; do
        if [[ $i != 0 && ${choices[i]} == none ]]; then continue; fi
        algorithm "${choices[i]}" "${uses[i]}" >/dev/null || return 1
    done
    algo=$(algorithm "${choices[0]}" cert) || return 1
    [[ -z $(inventory) ]] || return 1
    until gpg --quick-generate-key "$1" "$algo" cert "$2"; do
        # Never replay an operation that might already have created a key.
        [[ -t 0 && -n ${GNUPGHOME:-} ]] || return 1
        if compgen -G "$GNUPGHOME/private-keys-v1.d/*" >/dev/null ||
           compgen -G "$GNUPGHOME/openpgp-revocs.d/*" >/dev/null; then return 1; fi
        local existing
        existing=$(gpg --with-colons --list-keys) || return 1
        [[ $existing != *pub:* ]] || return 1
        echo 'Primary key creation failed. Retry with the same settings?' >&2
        confirm RETRY
    done
    key=$(primary) || return 1
    for i in 1 2 3; do
        use=${uses[i]}
        if [[ ${choices[i]} != none ]]; then
            add_subkey "$key" "$use" "$3" "${choices[i]}" || return 1
        fi
    done
}

export_key() {
    local key
    key=$(primary)
    case $2 in
        public|daily)
            gpg --armor --output "$1/public.asc" --export "$key"
            if [[ $2 == daily ]]; then
                protected_gpg "$1/daily.asc" "" --armor --export-secret-subkeys "$key"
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
    local tmp key caps kind
    local -a flags=()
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
    caps=$(gpg --with-colons --list-keys | gawk -F: '$1=="pub"{print $12}')
    echo keyforge > "$tmp/plain"
    if [[ $caps == *S* ]]; then
        protected_gpg "$tmp/sig" "" -u "$key" -b "$tmp/plain"
        gpg --verify "$tmp/sig" "$tmp/plain"
    fi
    if [[ $caps == *E* ]]; then
        kind=$(encryption_kind "$key")
        if [[ $kind == hybrid ]]; then flags+=(--require-pqc-encryption); fi
        gpg "${flags[@]}" --trust-model always -r "$key" -o "$tmp/message" -e "$tmp/plain"
        protected_gpg "$tmp/decrypted" "" -d "$tmp/message"
        cmp "$tmp/decrypted" "$tmp/plain"
    else
        echo "No active encryption key. Round trip skipped." >&2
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
    protected_gpg "$stage/secret.gpg" "" --export-options backup --export-secret-keys "$key"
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
        protected_gpg "" "" --quick-set-expire "$key" "$expiry"
    else
        (( $# > 0 ))
        for target; do subkey_index "$target" >/dev/null; done
        protected_gpg "" "" --quick-set-expire "$key" "$expiry" "$@"
    fi
}

revoke() {
    local index
    index=$(subkey_index "$2")
    [[ $3 =~ ^[0123]$ ]]
    # GnuPG has no --quick-revoke-subkey. Only feed the edit dialogue, never PINs.
    local commands
    printf -v commands 'key %s\nrevkey\ny\n%s\n\ny\nsave' "$index" "$3"
    protected_gpg "" "$commands" --batch --command-fd 4 --edit-key "$1"
    inventory | grep "^$2 .* revoked$" >/dev/null
}

# Join by grip, never by the order in which the agent lists its keys.
protection_rows() {
    local listing info
    listing=$(gpg --with-colons --with-keygrip --list-secret-keys) || return 1
    info=$(gpg-connect-agent --no-autostart 'KEYINFO --list' /bye) || return 1
    gawk '
        $1=="S" && $2=="KEYINFO" && $4=="D" {
            if ($8=="P") state[$3]="protected"
            if ($8=="C") state[$3]="unprotected"
        }
        /^sec:|^ssb:/ {
            split($0,f,":"); kind=f[1]; usage=toupper(substr(f[12],1,1)); id=""
        }
        /^fpr:/ {split($0,f,":"); id=f[10]}
        /^grp:/ && kind && id {
            split($0,f,":"); grip=f[10]
            status=(grip in state ? state[grip] : "unknown")
            print kind,usage,id,grip,status
            kind=""
        }' <<< "$info
$listing"
}

show_protection() {
    protection_rows | gawk '{print "  " $1 " [" $2 "] " $3 " " $5}'
}

edit_subkeys() {
    local rows kind usage id grip state choice i reply
    local -a labels=() grips=()
    primary >/dev/null || return 1
    rows=$(protection_rows) || return 1
    while read -r kind usage id grip state; do
        [[ $kind == ssb && $state != unknown && $grip =~ ^[A-F0-9]{40}$ ]] || continue
        labels+=("[$usage] $id $state")
        grips+=("$grip")
    done <<< "$rows"
    (( ${#labels[@]} )) || { echo 'No editable local subkeys.' >&2; return 1; }
    choose_one choice 'Change passphrase on' --default-first cancel all "${labels[@]}" || return 1
    [[ $choice != cancel ]] || return 0
    echo "Selected: $choice. An empty new passphrase leaves the subkey unprotected."
    echo 'Changes apply immediately. Back up again when finished.'
    confirm CHANGE
    changing_home=$GNUPGHOME
    for i in "${!labels[@]}"; do
        [[ $choice == all || $choice == "${labels[i]}" ]] || continue
        echo "Changing ${labels[i]}"
        # Assuan failures can exit zero. Never display a returned cache nonce.
        reply=$(gpg-connect-agent --no-autostart "PASSWD ${grips[i]}" /bye) || return 1
        if [[ ${reply##*$'\n'} != OK ]]; then
            echo 'Change failed or cancelled. Check list before retrying.' >&2
            return 1
        fi
    done
    stop_agent "$changing_home" || return 1
    unset changing_home
    show_protection
}
