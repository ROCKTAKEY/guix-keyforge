"""Boot the supplied Live ISO twice, replacing the vault between boots."""
from pathlib import Path
import secrets
import socket
import struct
import subprocess
import sys
import tempfile
import time


def boot(directory, iso, phase, passphrase):
    serial = directory / "serial"
    serial.write_bytes(b"")
    monitor = directory / "monitor"
    monitor.unlink(missing_ok=True)
    terminal = directory / "pinentry"
    terminal.unlink(missing_ok=True)
    test = directory / "fixture"
    data = f"phase={phase}\n".encode() + Path("tests/guest.sh").read_bytes()
    test.write_bytes(data.ljust((len(data) // 512 + 1) * 512, b" "))
    args = [
        "qemu-system-x86_64", "-m", "3072", "-smp", "2", "-accel", "tcg",
        "-display", "none", "-no-reboot",
        "-serial", f"file:{serial}", "-serial", f"unix:{terminal},server,nowait",
        "-monitor", f"unix:{monitor},server,nowait",
        "-smbios", "type=1,product=KeyforgeTest",
        "-netdev", "hubport,id=isolated,hubid=0", "-device", "virtio-net-pci,netdev=isolated",
        "-object", f"filter-dump,id=capture,netdev=isolated,file={directory}/{phase}.pcap",
        "-device", "qemu-xhci",
        "-device", "virtio-rng-pci",
        "-drive", f"file={directory}/internal,format=raw,if=virtio",
        "-drive", f"file={test},format=raw,if=virtio,readonly=on",
    ]
    if phase == "original":
        args += ["-drive", f"file={directory}/boot,format=raw,id=stick,if=none",
                 "-device", "usb-storage,drive=stick,serial=boot,bootindex=1"]
    else:
        args += ["-boot", "d", "-cdrom", str(iso)]
    for name in (phase, "backup", "transfer"):
        args += ["-drive", f"file={directory}/{name},format=raw,id={name},if=none",
                 "-device", f"usb-storage,drive={name},serial={name}"]
    with subprocess.Popen(args) as vm:
        try:
            deadline = time.monotonic() + 1000
            while (not monitor.exists() or not terminal.exists()) and vm.poll() is None and time.monotonic() < deadline:
                time.sleep(.2)
            with socket.socket(socket.AF_UNIX) as sock, socket.socket(socket.AF_UNIX) as tty:
                # ttyS1 carries only the real pinentry dialogue. Never log it.
                tty.connect(str(terminal))
                tty.setblocking(False)
                pending = b""
                prompts = repeats = vault_prompts = 0
                waited = wrong_unlock = False
                sock.connect(str(monitor))
                retry = time.monotonic() + 15
                while time.monotonic() < deadline and vm.poll() is None:
                    try:
                        pending += tty.recv(8192)
                    except BlockingIOError:
                        pass
                    if b"LUKS vault" in pending and pending.endswith(b"Passphrase: "):
                        vault_prompts += 1
                        tty.sendall(b"disposable-keyforge-test\n")
                        pending = b""
                    elif pending.endswith((b"Passphrase: ", b"Repeat: ")):
                        repeat = pending.endswith(b"Repeat: ")
                        repeats += int(repeat)
                        prompts += 1
                        cancel = phase == "original" and prompts == 1
                        print(phase, "pinentry", prompts, "cancel" if cancel else "reply", flush=True)
                        # Mismatch the first repeat. The same wizard must recover.
                        reply = passphrase
                        if phase == "original" and repeat and repeats == 1:
                            reply += b"x"
                        elif phase == "original" and not repeat and repeats == 1 and not waited:
                            # Exercise the previous 60-second pinentry-tty cutoff.
                            time.sleep(65)
                            waited = True
                        elif (phase == "original" and not repeat and not wrong_unlock
                              and b"Restored " in serial.read_bytes()):
                            # Fail the first use of a restored secret key during verification.
                            reply += b"x"
                            wrong_unlock = True
                        tty.sendall(b"\x04" if cancel else reply + b"\n")
                        pending = b""
                    output = serial.read_text(errors="replace")
                    if "PASS" in output.splitlines() or "FAIL at " in output:
                        if passphrase in output.encode() or "No pinentry" in output:
                            raise RuntimeError("pinentry failed or exposed test input")
                        print(output, flush=True)
                        if "PASS" not in output.splitlines():
                            raise RuntimeError(phase)
                        if vault_prompts != (2 if phase == "original" else 0):
                            raise RuntimeError("unexpected number of LUKS prompts")
                        if prompts < 2 or (phase == "original" and (repeats < 2 or not waited or not wrong_unlock)):
                            raise RuntimeError("Expected real pinentry prompts")
                        return
                    if "START" not in output and time.monotonic() > retry:
                        # Use a normal console login. No test service in the production ISO.
                        for char in "root\nbash /dev/vdb\n":
                            key = {"\n": "ret", " ": "spc", "/": "slash"}.get(char, char)
                            sock.sendall(f"sendkey {key} 25\n".encode())
                            time.sleep(.09 if char != "\n" else 1)
                        retry = time.monotonic() + 12
                    time.sleep(.5)
            raise RuntimeError(f"{phase}: guest exited or timed out without a result")
        finally:
            vm.terminate()
            vm.wait(timeout=10)


if __name__ == "__main__":
    iso = Path(sys.argv[1]).resolve(strict=True)
    if not iso.is_file():
        raise ValueError("Expected a regular ISO file")
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        for disk in ("internal", "original", "backup", "transfer", "fresh"):
            with (directory / disk).open("wb") as f:
                f.truncate(128 << 20)
        # Use only regular files owned by this test as writable disks.
        stick = directory / "boot"
        subprocess.run(["dd", f"if={iso}", f"of={stick}", "bs=4M", "conv=fsync",
                        "status=none"], check=True)
        # A typical new drive has a single FAT32 partition, starting at 1 MiB.
        backup = directory / "backup"
        with backup.open("r+b") as disk:
            disk.seek(446)
            disk.write(struct.pack("<B3xB3xII", 0, 0x0C, 2048, backup.stat().st_size // 512 - 2048))
            disk.seek(510)
            disk.write(b"\x55\xaa")
        subprocess.run(["mkfs.fat", "-F", "32", "--offset=2048", str(backup)], check=True)
        passphrase = secrets.token_hex(16).encode()
        for phase in ("original", "fresh"):
            boot(directory, iso, phase, passphrase)
            subprocess.run(["cmp", "-n", str(iso.stat().st_size), iso, stick], check=True)
            # An empty libpcap capture contains only its 24-byte file header.
            if (directory / f"{phase}.pcap").stat().st_size != 24:
                raise RuntimeError("unexpected network traffic or invalid capture")
            with (directory / "internal").open("rb") as f:
                while chunk := f.read(1 << 20):
                    if any(chunk):
                        raise RuntimeError("internal disk modified")
