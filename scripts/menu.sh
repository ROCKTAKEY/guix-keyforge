#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/session.sh"

# Only the child reading a line or running an action exits on Ctrl+C.
trap ':' INT
read_action() {
    trap 'exit 130' INT
    local line
    # Read by complete_field inside Readline.
    # shellcheck disable=SC2034
    local -a candidates=(profiles backups discard send init eject lsblk list create export add renew revoke subpass passphrase backup all verify restore transition quit)
    read -e -r -t 1800 -p 'Action (30 min timeout, Tab for choices): ' line || return $?
    printf '%s' "$line"
}

# Keep mounts and vault agents between actions. Run each script with its own
# errexit context and positional arguments, even after a cancellation.
run_action() (
    set -euo pipefail
    trap 'finish_action $? menu' EXIT
    trap 'exit 130' INT
    trap 'exit 1' TERM HUP
    local script=$1
    shift
    if [[ $script == profiles ]]; then
        open_volume vault
        manage_profile
    elif [[ $script == backups || $script == discard ]]; then
        open_volume backup
        if [[ $script == backups ]]; then list_backups; else discard_pending; fi
    elif [[ $script == send ]]; then
        export_all
    elif [[ $script == subpass ]]; then
        vault
        edit_subkeys
    elif [[ $script == eject ]]; then
        eject_volume
    elif [[ $script == init ]]; then
        bash "${base:?}/initialize-storage.sh"
    elif [[ $script == list ]]; then
        open_volume vault
        list_profiles
    else
        # shellcheck source=/dev/null
        source "${base:?}/$script"
    fi
)

while :; do
    if [[ -n ${input_tty:-} ]]; then stty "$input_tty"; fi
    echo
    echo 'Drives stay open. Vault passphrases may be cached for 30 min. Quit before leaving.'
    for role in vault backup transfer; do
        if [[ -f ${work:?}/$role.device ]]; then echo "$role: $(cat "$work/$role.device")"; fi
    done
    echo 'init   eject   lsblk   list   create   export   add   renew   revoke   subpass   passphrase'
    echo 'profiles   send (export all)   backups (list)   discard (unfinished only)'
    echo 'backup   all (back up all)   verify   restore   transition   quit'
    rc=0
    action=$(read_action) || rc=$?
    case $rc in
        0) ;;
        130) echo; continue ;;
        *) break ;;
    esac
    case $action in
        quit|q) break ;;
        lsblk) show_disks || echo "Cannot list disks." >&2; continue ;;
        list) args=(list) ;;
        profiles|backups|discard|send|init|eject|subpass) args=("$action") ;;
        create|export|renew|backup|restore|transition) args=("$action-key.sh") ;;
        all) args=(backup-key.sh --all) ;;
        verify) args=(verify-backup.sh) ;;
        add|revoke) args=("$action-subkey.sh") ;;
        passphrase) args=(change-passphrase.sh) ;;
        *) echo 'Unknown action.' >&2; continue ;;
    esac
    if [[ -t 0 ]]; then history -s "$action"; fi
    set +e
    run_action "${args[@]}"
    rc=$?
    set -e
    case $rc in
        0) ;;
        130) echo 'Action cancelled. Returning to menu.' ;;
        *) echo 'Action cancelled or failed. Check the messages above.' >&2 ;;
    esac
done
echo 'Closing drives...'
