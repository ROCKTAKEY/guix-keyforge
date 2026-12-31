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

    # Authenticate through a pair of pipes. No listener, network or host keys.
    ssh-keygen -q -t ecdsa -b 521 -N '' -f "$work/host"
    cat > "$work/sshd_config" <<EOF
HostKey $work/host
AuthorizedKeysFile $work/out/id.pub
# The private test directory lives under the world-writable /dev/shm.
StrictModes no
AuthenticationMethods publickey
DisableForwarding yes
ForceCommand internal-sftp
Subsystem sftp internal-sftp
EOF
    echo "test.invalid $(cat "$work/host.pub")" > "$work/known"
    sftp -q -b /dev/null -F /dev/null -i "$work/out/id.pub" \
        -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes \
        -o "UserKnownHostsFile=$work/known" \
        -o "ProxyCommand=$(command -v sshd) -i -e -f $work/sshd_config" test.invalid
)
