# shellcheck shell=bash
# Called from keys.sh with only the exported subkeys available.
(
    cd "${work:?}" || exit
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
    git init -q repo
    git -C repo -c user.name=Test -c user.email=test@example.invalid \
        commit -q --allow-empty -S"${fp:?}" -m test
    GNUPGHOME=$work/public/home git -C repo verify-commit HEAD
)
(
    echo enable-ssh-support > "$GNUPGHOME/gpg-agent.conf"
    gpg --with-keygrip --with-colons -K |
        gawk -F: '$1=="ssb" {auth=$12~/a/} auth && $1=="grp" {print $10}' > "$GNUPGHOME/sshcontrol"
    gpgconf --kill gpg-agent
    gpgconf --launch gpg-agent
    SSH_AUTH_SOCK=$(gpgconf --list-dirs agent-ssh-socket)
    export SSH_AUTH_SOCK
    ssh-add -T "$work/out/id.pub"
)
