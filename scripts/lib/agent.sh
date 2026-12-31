# shellcheck shell=bash
# GnuPG in Guix looks for pinentry under its own store prefix. Pass the
# terminal frontend to every agent it spawns, including after an agent restart.
# No store paths or configuration files are written to the removable media.
agent=$(type -P gpg-agent)
frontend=$(realpath "$(dirname "${BASH_SOURCE[0]}")/pinentry.sh")
[[ $agent == /* && -x $frontend ]] && type -P pinentry-tty >/dev/null || { echo 'Missing gpg-agent or pinentry-tty.' >&2; exit 1; }
gpg() {
    command gpg --agent-program "$agent|--pinentry-program=$frontend" "$@"
}
