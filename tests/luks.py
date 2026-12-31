"""Real pinentry and a disposable agent. No block devices or host keyrings."""
import os
import pty
import select
import subprocess
import tempfile
from pathlib import Path

# Mock only cryptsetup. Check the exact pipe bytes, including spaces and
# Assuan-sensitive characters, without echoing them to the terminal.
scenario = r"""
set -euo pipefail
source scripts/lib/storage.sh
source scripts/lib/agent.sh
GPG_TTY=$(tty)
export GPG_TTY
trap 'forget_luks' EXIT
cryptsetup() {
    if [[ $1 == luksUUID ]]; then echo uuid; return; fi
    [[ $1 == open && $2 == fake ]] || exit 3
    if [[ ${!#} == --key-file=- ]]; then
        [[ $3 == vault || $3 == backup ]] || exit 3
        cmp -s - <(printf '%s' ' example%+test ') || return 2
        if [[ $3 == backup && $different == yes ]]; then return 2; fi
        touch "$work/$3.pipe"
    else
        [[ $3 != vault ]] || exit 3
        touch "$work/$3.manual"
    fi
}
for different in no yes expired; do
    unlock_volume fake vault uuid vault
    touch "$work/vault.device"
    (finish_action 0 menu)
    [[ -f $work/vault.pipe && -d $work/luks-agent ]]
    unlock_volume fake transfer uuid transfer
    [[ -f $work/transfer.manual && -d $work/luks-agent ]]
    if [[ $different == expired ]]; then
        gpg-connect-agent --homedir "$work/luks-agent" --no-autostart \
            'CLEAR_PASSPHRASE keyforge:vault' /bye >/dev/null
    fi
    unlock_volume fake backup uuid backup
    [[ ! -e $work/luks-agent ]]
    if [[ $different == no ]]; then
        [[ -f $work/backup.pipe && ! -f $work/backup.manual ]]
    else
        [[ -f $work/backup.manual && ! -f $work/backup.pipe ]]
    fi
    rm -f "$work"/*.pipe "$work"/*.manual "$work/vault.device"
done
unlock_volume fake vault uuid vault
touch "$work/vault.device"
(finish_action 0)
[[ ! -e $work/luks-agent ]]
echo PASS
"""
with tempfile.TemporaryDirectory(dir="/dev/shm") as directory:
    pid, fd = pty.fork()
    if not pid:
        os.environ["work"] = directory
        os.execlp("bash", "bash", "-c", scenario, "menu.sh")
    pending = b""
    count = 0
    try:
        while select.select([fd], [], [], 12)[0]:
            try:
                pending += os.read(fd, 4096)
            except OSError:
                break
            assert b"example%+test" not in pending
            if pending.endswith(b"Passphrase: "):
                assert b"LUKS vault" in pending and count < 5
                os.write(fd, b"wrong\n" if not count else b" example%+test \n")
                count += 1
                pending = b""
        else:
            raise TimeoutError("LUKS dialogue stalled")
        assert os.waitpid(pid, 0)[1] == 0 and count == 5 and b"PASS" in pending
    finally:
        os.close(fd)
        home = Path(directory) / "luks-agent"
        if home.exists():
            subprocess.run(["gpgconf", "--homedir", home, "--kill", "all"], check=True)
