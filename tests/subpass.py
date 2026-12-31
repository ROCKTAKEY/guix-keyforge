"""Change only one disposable subkey through the live terminal frontend."""
import os
import pty
import select
import subprocess
import tempfile

scenario = r"""
set -euo pipefail
source scripts/lib/agent.sh
source scripts/lib/gpg.sh
source scripts/lib/input.sh
source scripts/lib/storage.sh
export GPG_TTY
GPG_TTY=$(tty)
make_key() { gpg --batch --pinentry-mode loopback --passphrase disposable "$@"; }
make_key --quick-gen-key Test ed25519 cert 1y
for usage in sign auth; do make_key --quick-add-key "$(primary)" ed25519 "$usage" 1y; done
gpgconf --kill all
edit_subkeys
rows=$(protection_rows)
[[ $(gawk '{print $1,$2,$5}' <<< "$rows") == $'sec C protected\nssb S unprotected\nssb A protected' ]]
echo PASSED
"""
with tempfile.TemporaryDirectory(dir="/dev/shm") as home:
    pid, fd = pty.fork()
    if not pid:
        os.environ["GNUPGHOME"] = home
        os.execlp("bash", "bash", "-c", scenario)
    try:
        pending = b""
        for prompt, answer in [
            (b"[Enter = 1]: ", b"3"),
            (b"Enter to cancel): ", b"CHANGE"),
            (b"Passphrase: ", b"disposable"),
            (b"Passphrase: ", b""),
            (b"Repeat: ", b""),
            (b"[ye]? ", b"y"),
            (b"PASSED", None),
        ]:
            while prompt not in pending:
                if not select.select([fd], [], [], 25)[0]:
                    raise TimeoutError((prompt, pending[-400:]))
                try:
                    pending += os.read(fd, 4096)
                except OSError:
                    raise AssertionError((prompt, pending[-400:])) from None
                assert b"CACHE_NONCE" not in pending
            pending = pending.split(prompt, 1)[1]
            if answer is not None:
                os.write(fd, answer + b"\n")
        assert os.waitpid(pid, 0)[1] == 0
    finally:
        os.close(fd)
        subprocess.run(["gpgconf", "--homedir", home, "--kill", "all"], check=True)
