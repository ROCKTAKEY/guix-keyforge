"""Exercise real Readline and terminal signals with no devices or real keys."""
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import tempfile
import time


def exercise(root):
    pid, fd = pty.fork()
    if not pid:
        os.chdir(root)
        os.execlp("bash", "bash", "menu.sh")
    pending = b""

    def expect(token, send=b""):
        nonlocal pending
        if send:
            # Let Readline finish switching terminal modes after printing the prompt.
            time.sleep(0.05)
            os.write(fd, send)
        deadline = time.monotonic() + 10
        while token not in pending:
            if time.monotonic() > deadline or not select.select([fd], [], [], 10)[0]:
                raise AssertionError((token, pending))
            pending += os.read(fd, 8192)
        pending = pending.split(token, 1)[1]

    action = b"Tab for choices): "
    try:
        expect(action)
        expect(b"DISK LIST", b"lsb\t\n")
        expect(action)
        expect(b"junk", b"junk")
        expect(action, b"\x03")
        expect(b"New key name", b"cr\t\n")
        expect(b"Preset (required): ", b"test\n")
        expect(b"Choose one of:", b"persnal\n")
        expect(b"certification (", b"cus\t\n")
        expect(b"Choose one of:", b"hybrid\n")
        expect(b"signing (", b"nistp52\t\n")
        expect(b"authentication (", b"\x1b[A\n")
        expect(b"encryption (", b"none\n")
        expect(b"Name <email>: ", b"hy\t\n")
        expect(b"cancelme", b"cancelme")
        expect(b"Removed empty profile: test", b"\x03")
        expect(action)
        expect(b"New key name", b"\x1b[A\n")
        expect(b"Preset (required): ", b"test\n")
        expect(b"Name <email>: ", b"per\t\n")
        expect(b"Primary validity", b"Test\n")
        expect(b"Subkey validity", b"\n")
        expect(b"Type RETRY", b"\n")
        expect(b"REUSED SETTINGS", b"RETRY\n")
        expect(b"Kept vault profile test")
        expect(action)
        expect(b"Unlock failed.", b"li\t\n")
        expect(b"UNLOCKED")
        expect(action)
        expect(b"Closing drives...", b"q\t\n")
        expect(b"SESSION CLOSED")
    finally:
        os.close(fd)
        if not os.waitpid(pid, os.WNOHANG)[0]:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)


with tempfile.TemporaryDirectory(dir="/dev/shm") as directory:
    root = Path(directory) / "scripts"
    shutil.copytree("scripts", root)
    (root / "lib/agent.sh").write_text(r"""
gpgconf() { :; }
gpg() {
    if [[ $1 == --quick-generate-key ]]; then
        [[ $2 == Test && $3 == nistp521 && $4 == cert && $5 == 2y ]] || exit 2
        if [[ -e seen ]]; then
            echo 'REUSED SETTINGS'
            mkdir "$GNUPGHOME/private-keys-v1.d"
            touch "$GNUPGHOME/private-keys-v1.d/partial"
            return 1
        fi
        touch seen
        return 1
    fi
}
""")
    with (root / "lib/storage.sh").open("a") as f:
        f.write(r"""
start_session() {
    work=$PWD
    mkdir vault
    trap 'echo SESSION CLOSED' EXIT
}
show_disks() { echo "DISK LIST"; }
open_volume() {
    if [[ $script == list ]]; then unlock_volume fake test uuid; fi
}
cryptsetup() {
    if [[ $1 == luksUUID ]]; then echo uuid; return; fi
    [[ $* == 'open fake test --tries 1 --timeout 0' ]] || exit 2
    if [[ ! -e tried ]]; then touch tried; return 2; fi
    echo UNLOCKED
}
""")
    exercise(root)

# Format retries require a terminal. Mock every operation on the device.
with tempfile.TemporaryDirectory(dir="/dev/shm") as directory:
    pid, fd = pty.fork()
    if not pid:
        os.environ["work"] = directory
        os.execlp("bash", "bash", "-ec", r"""
source scripts/lib/storage.sh
udevadm() { :; }
inspect_target() {
    if [[ $scenario == swap && -f $work/attempt ]]; then echo 2; else echo 1; fi
}
cryptsetup() {
    [[ $* == 'luksFormat --type luks2 --verify-passphrase --batch-mode --label kf-transfer fake' ]] || exit 3
    if [[ -f $work/attempt ]]; then
        [[ $scenario == retry ]] || exit 4
        return 0
    fi
    touch "$work/attempt"
    if [[ $scenario == error ]]; then return 5; fi
    return 2
}
for scenario in retry swap error; do
    rm -f "$work/attempt"
    if format_volume fake 1 kf-transfer; then
        [[ $scenario == retry ]]
    else
        [[ $scenario != retry ]]
    fi
    [[ -f $work/attempt ]]
done
""")
    assert os.waitpid(pid, 0)[1] == 0
    os.close(fd)
