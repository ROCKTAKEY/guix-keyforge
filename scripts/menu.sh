#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/lib/session.sh"

# Keep only the mounts between actions. Run each script with its own
# errexit context and positional arguments, even after a cancellation.
run_action() (
    set -euo pipefail
    trap 'finish_action $?' EXIT
    trap 'exit 1' INT TERM HUP
    local script=$1
    shift
    if [[ $script == list ]]; then
        open_volume vault
        list_profiles
    else
        # shellcheck source=/dev/null
        source "${base:?}/$script"
    fi
)

while :; do
    echo
    echo 'Unlocked drives stay open. Quit before unplugging or leaving.'
    for role in vault backup transfer; do
        if [[ -f ${work:?}/$role.device ]]; then echo "$role: $(cat "$work/$role.device")"; fi
    done
    echo 'list   create   export   add   renew   revoke   passphrase'
    echo 'backup   all (back up all)   verify   restore   transition   quit'
    read -r -t 300 -p 'Action (5 min idle timeout here): ' action || break
    case $action in
        quit|q) break ;;
        list) args=(list) ;;
        create|export|renew|backup|restore|transition) args=("$action-key.sh") ;;
        all) args=(backup-key.sh --all) ;;
        verify) args=(verify-backup.sh) ;;
        add|revoke) args=("$action-subkey.sh") ;;
        passphrase) args=(change-passphrase.sh) ;;
        *) echo 'Unknown action.' >&2; continue ;;
    esac
    set +e
    run_action "${args[@]}"
    rc=$?
    set -e
    if (( rc )); then echo 'Action cancelled or failed. Check the messages above.' >&2; fi
done
echo 'Closing drives...'
