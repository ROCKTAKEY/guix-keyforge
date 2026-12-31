# shellcheck shell=bash
# GnuPG in Guix looks for pinentry under its own store prefix. Pass the
# terminal frontend to every agent it spawns, including after an agent restart.
# No store paths or configuration files are written to the removable media.
agent=$(type -P gpg-agent)
frontend=$(realpath "$(dirname "${BASH_SOURCE[0]}")/pinentry.sh")
[[ $agent == /* && -x $frontend ]] && type -P pinentry-tty >/dev/null || { echo 'Missing gpg-agent or pinentry-tty.' >&2; exit 1; }
gpg() {
    local program=$agent
    if [[ ${0##*/} == menu.sh && ${GNUPGHOME:-} == "${work:?}/vault/"* ]]; then
        program=$(realpath "$(dirname "${BASH_SOURCE[0]}")/menu-agent.sh") || return 1
    fi
    command gpg --agent-program "$program|--pinentry-program=$frontend" "$@"
}
