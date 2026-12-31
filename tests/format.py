"""Check the live cryptsetup dialogue on a throwaway RAM file only."""
import os
import pty
import select
import shutil
import tempfile

if not shutil.which("cryptsetup"):
    print("No cryptsetup in PATH, skipping the real format dialogue")
    raise SystemExit

scenario = r"""
set -euo pipefail
source scripts/lib/storage.sh
udevadm() { :; }
inspect_target() { [[ $1 == "$image" && -f $image && ! -b $image ]] && echo 1; }
cryptsetup() {
    [[ ${!#} == "$image" && -f $image && ! -b $image ]] || exit 3
    command cryptsetup "$@" --pbkdf pbkdf2 --pbkdf-force-iterations 1000
}
format_volume "$image" 1 kf-transfer
command cryptsetup isLuks --type luks2 "$image"
printf disposable | command cryptsetup open --test-passphrase --key-file=- "$image"
echo PASSED
"""

with tempfile.NamedTemporaryFile(dir="/dev/shm") as image:
    image.truncate(32 * 1024 * 1024)
    pid, fd = pty.fork()
    if not pid:
        os.environ.update(image=image.name, LC_ALL="C")
        os.execlp("bash", "bash", "-c", scenario)
    try:
        buf = b""
        for prompt, reply in [
            (b": ", b"disposable"),
            (b"Verify passphrase: ", b"typo"),
            (b"Passphrase rejected.", None),
            (b": ", b"disposable"),
            (b"Verify passphrase: ", b"disposable"),
            (b"PASSED", None),
        ]:
            while prompt not in buf:
                assert select.select([fd], [], [], 20)[0], (prompt, buf)
                try:
                    buf += os.read(fd, 4096)
                except OSError:
                    raise AssertionError((prompt, buf)) from None
                assert b"disposable" not in buf and b"typo" not in buf
            buf = buf.split(prompt, 1)[1]
            if reply:
                os.write(fd, reply + b"\n")
        assert os.waitpid(pid, 0)[1] == 0
    finally:
        os.close(fd)
