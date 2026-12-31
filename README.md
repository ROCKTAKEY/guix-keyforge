# guix-keyforge

English | [日本語](README.ja.md)

A Guix System Live ISO for managing personal OpenPGP keys offline. Keep the
primary secret key offline and take only the subkeys you need for Git signing,
SSH authentication, and decryption to your everyday computer.

![Keep the primary secret key in the vault and backup. Only the transfer drive goes to the everyday PC.](diagrams/drives.svg)

**First time?** [Prepare and boot](#start) → [Create keys](#create) → [Export](#export) → [Check the backup](#verify) → [Set up your PC](#daily)

| Situation | Procedure | Drives besides the boot USB |
| --- | --- | --- |
| Vault lost or damaged | [Restore a key](#restore) | Backup and destination vault |
| Subkey compromised | [Revoke immediately](#compromised) | Vault, backup, transfer |
| Key expiring or expired | [Renew](#renew) | Vault, backup, transfer |
| Several keys to preserve | [Back up all profiles](#backup) | Vault, backup |
| Moving to another PC | [Export subkeys](#export) | Vault, transfer |
| Replacing keys | [Rotate a subkey](#rotate) / [Replace a primary](#primary) | Vault, backup, transfer |

[Select a profile](#profiles) · [Change a passphrase](#passphrase) · [Shut down](#finish) · [Automated tests](#tests)

<a id="start"></a>

## 01 · Prepare the drives and boot

**Only the transfer drive connects to your everyday computer.** The diagram above shows a `daily` export.

| Drive | Purpose | Contents |
| --- | --- | --- |
| Boot USB | Start the offline environment | Live ISO |
| `vault` | Create and update keys | Primary keys and subkeys |
| `backup` | Store separately from the vault | Keys and revocation certificates |
| `transfer` | Carry files to your everyday PC | Selected exports |

[Write the boot USB](#write-iso) → Boot offline → [Initialize the data drives](#initialize)

Write the ISO directly to the boot drive. The vault, backup and transfer drives each use a whole-disk LUKS2 volume with ext4 inside.

<details>
<summary>Text diagram for the console</summary>

```text
[Boot USB] -> [Offline Live system]
                |
                +-- [Vault USB] Primary key and subkeys
                        |
                        +-- All keys + revocation cert --> [Backup USB]
                        |
                        +-- Public key + secret subkeys --> [Transfer USB]
                                                                   |
                                                                   v
                                                              [Everyday PC]
```

</details>

![Build the ISO, disconnect Ethernet and Wi-Fi, then boot from USB](diagrams/boot.svg)

### On the build machine

Run this at the repository root with Guix installed. The first build may need network access.

```sh
iso=$(guix time-machine -C channels.scm -- system image -t iso9660 system.scm)
ls -lh "$iso"
```

<a id="write-iso"></a>

### Write the ISO to a boot USB on Linux

> **This destroys data on the destination.** Disconnect the vault, backup and transfer drives. Continue in the same Bash session used for the build.

1. Run the following command before and after inserting the boot USB. Identify the new disk by size, model and serial number. Use an expendable USB drive larger than the ISO.

```sh
lsblk -o PATH,TYPE,TRAN,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS
```

2. Unmount each automatically mounted partition, for example with `sudo umount /dev/sdX1`. Check the list again. The drive and all its children must have empty mount points.
3. Enter the **whole disk** path you identified (such as `/dev/sdX`). Do not enter a numbered partition.

```sh
read -r -p 'Boot USB disk: ' usb
lsblk -o PATH,TYPE,TRAN,SIZE,MODEL,SERIAL,FSTYPE,MOUNTPOINTS "$usb"
```

4. Recheck that the displayed disk is the boot USB before running this block. Do not disconnect or replace drives during the operation.

```sh
(
  set -eu
  command -v cmp >/dev/null || { echo "Install diffutils first" >&2; exit 1; }
  test -s "$iso" && test -f "$iso" || exit 1
  test -b "$usb"
  test "$(lsblk -dnro TRAN,TYPE,RO "$usb")" = 'usb disk 0'
  seq=$(cat "/sys/class/block/$(basename "$(realpath "$usb")")/diskseq")
  test -n "$seq"
  bytes=$(stat -Lc %s "$iso")
  test "$(sudo blockdev --getsize64 "$usb")" -ge "$bytes"
  read -r -p "Type ERASE $usb to overwrite it: " answer
  test "$answer" = "ERASE $usb"
  mounts=$(lsblk -nro MOUNTPOINTS "$usb")
  test -z "$mounts"
  types=$(sudo lsblk -nro FSTYPE "$usb")
  case "$types" in *crypto_LUKS*) echo 'Refusing LUKS media' >&2; exit 1 ;; esac
  test "$(cat "/sys/class/block/$(basename "$(realpath "$usb")")/diskseq")" = "$seq"
  sudo dd if="$iso" of="$usb" bs=4M conv=fsync,nocreat status=progress
  sudo cmp -n "$bytes" "$iso" "$usb"
  echo 'Boot USB verified'
)
```

5. Safely eject the drive after `Boot USB verified` appears. If it does not appear, check for errors and verify the destination. Select this drive in the target computer’s boot menu.

### On every live boot

Unplug Ethernet and disable Wi-Fi before booting. Log in as `root` and check the keyboard layout and UTC clock.

```sh
unset HISTFILE
date -u
cd /etc/keyforge/scripts
lsblk -o PATH,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS
```

- Correct the clock with `date -u -s 'YYYY-MM-DD HH:MM:SS'` if needed. Prompts are in English and assume a US keyboard.
- Open `less /etc/keyforge/README.md` or `less /etc/keyforge/README.ja.md` for the offline guides.
- Use trusted drives. Match the capacity, serial number and UUID against your records before selecting the drive by number. Leave drives connected during operations.

> **Passphrases**
> Enter them only at pinentry or cryptsetup prompts. Avoid screen recording and shell tracing. Keep an independent record of LUKS and key passphrases in case you lose a drive.

Key operations use the live system’s `pinentry-tty`. If an older image reported `No pinentry`, update only the boot USB. Keep the existing vault and keys.

### Run several operations

Run `bash menu.sh` in `/etc/keyforge/scripts`. Use `list` to open the vault, `create` to create a key, `backup` to save one profile or `all` to save all profiles. Each USB is unlocked on first use. Use `lsblk` to check connected drives. Choose each drive by number, or press Enter for the only candidate. The menu reuses each open drive until you eject it or quit.

Open the vault first. When you select a backup drive in the same menu, Keyforge tries the vault’s LUKS passphrase once. If the passphrases differ or the cache has expired, enter the backup passphrase at the prompt. A separate agent holds the vault passphrase in memory for up to 30 minutes and discards it after the attempt or when you quit. Transfer drives, initialization and standalone scripts do not use this cache. Existing USB passphrases are unchanged.

For each vault profile, `gpg-agent` can reuse a passphrase for up to 30 minutes from when it was cached. Repeated use does not extend that limit. The scripts never save passphrases to disk. Expect separate prompts for different keys, secret key exports and independent restore checks. The menu stops vault agents when you quit or the action prompt times out. Changing a passphrase clears the affected agent before backup.

**Use `eject` before unplugging a drive and `quit` before leaving.** See [how to shut down safely](#finish). Standalone scripts still close drives after each operation.

| Task | Input |
|---|---|
| Inspect drives | Enter `lsblk` to see devices, serials, UUIDs and mount points without unlocking anything. |
| Select an item | Enter the displayed number for a USB drive, profile, backup generation or export type. Press Enter when only one choice is available or to skip export. |
| Complete a choice | Press Tab to complete commands, existing profile names and algorithms. Multiple matches appear as a list. Try `cr` followed by Tab for `create`. |
| Recall a choice | Use ↑ and ↓ for menu commands and choices from the current action. History stays in memory. Passphrases and confirmation responses are excluded. |
| Correct a field | Ctrl+U clears text to the left of the cursor. An invalid preset or algorithm prompts you again immediately. |
| Cancel | Ctrl+C cancels the current line or action and returns to the menu. Drives stay open. Completed writes are preserved. |
| End the session | Enter `quit` to close the drives. The 30-minute timeout applies only at the `Action` prompt. It pauses during commands and passphrase entry. |

The pinentry prompt allows 30 minutes for GPG passphrases and for the `LUKS vault` prompt in the menu. Direct cryptsetup unlock prompts have no input timeout. If you mistype a passphrase, enter it again at the prompt. If primary key generation fails before any key is stored, enter `RETRY` when prompted to reuse the same settings. Check `list` if a partial key remains.

Cancelling creation removes a newly created empty profile directory. Keys or unexpected files are retained on the vault. Use `list` to check the result.

<a id="initialize"></a>

### Initialize each data USB with LUKS2 and ext4 in the live system

> **Initialization destroys the selected drive’s contents.** Never initialize an existing vault or backup. Other drives can stay open. If they look alike, eject and disconnect unrelated data drives first.

1. Choose `init` in the menu or run `bash initialize-storage.sh` in `/etc/keyforge/scripts`.
2. Choose `vault`, `backup` or `transfer`. Match the size, model and serial, then select the drive by number. Device names can change on reconnection.
3. Type the displayed confirmation, for example `ERASE transfer /dev/sdX` for a transfer drive at that path. Press Enter on an empty line to cancel.
4. Enter the LUKS passphrase twice. A mismatch repeats only the pair of prompts. Unlock once more to create ext4. Check for `Ready:` and `closed` and record the UUID. If interrupted after LUKS creation, inspect with `lsblk` before proceeding.

Use an unmounted writable USB with no signatures or partitions, or FAT/exFAT on the whole disk or its only MBR partition (partition 1). Two-partition MBR diagnostic sticks qualify only if the first partition has no signature or FAT and the second has FAT. Existing LUKS, ISO and GPT drives are excluded. Replace media with recurring I/O errors.

### Working with three USB ports

Keep the boot USB and vault connected. Use the third port as follows.

1. Run `all` to back up all profiles. If prompted for an export while the backup is connected, choose `skip`.
2. Choose `eject` → `backup`. **Wait for `Safe to unplug`** before removing it. On `DO NOT UNPLUG`, close open files and retry. The vault and its GPG cache stay open.
3. Connect the transfer drive and use `init` → `transfer` only on first use. Choose `send` → `daily` to write public keys and secret subkeys under `export.*/<profile>/`. Use `export` for one profile.
4. Choose `eject` → `transfer`. Import each profile separately on your everyday PC. Remove unnecessary secret copies after checking the import.

Use a separate LUKS passphrase for the transfer drive because you enter it on the everyday PC. One option is 6–8 words sampled independently at random from a 7,776-word list.

### Inspect keys and backups

| Action | What to expect |
| --- | --- |
| `list` | `sec` identifies a secret primary, `ssb` a secret subkey and `sec#` a missing primary secret. Public listings use `pub` and `sub`. Protection is shown as `protected`, `unprotected` or `unknown`. |
| `subpass` | Choose a profile, then one subkey or `all`. Confirm with `CHANGE`. Enter a new passphrase for each. Leaving it empty and accepting the warning lets anyone with that secret subkey use it. The primary stays unchanged. Cancellation preserves completed changes. Check `list`, back up again and refresh everyday copies. |
| `backups` | Published generations passed a restore check at creation. Names include UTC time. Unfinished `.pending.*` entries show last modification time. Use `verify` to check recoverability now. |
| `discard` | Delete one unfinished backup with `DELETE pending`. Verify another copy first. A pending directory could contain your only secret key. |
| `profiles` | `remove` deletes an empty profile or moves a populated one to `retired/` on the vault. Bulk backups and exports exclude retired profiles. Use `recover` to return one without overwriting an existing name. |

Compare fingerprints to identify keys. A keygrip identifies a key to the agent and derives from public key data. Neither identifier is a passphrase.

<a id="create"></a>

## 02 · Create a key set

![The primary key certifies the signing, authentication, and decryption subkeys.](diagrams/keys.svg)

The primary key certifies the subkeys. You can replace the signing subkey without changing the SSH authentication key.

Have the vault and backup ready. Run the scripts from `/etc/keyforge/scripts` in the live environment.

```sh
bash create-key.sh
```

| Prompt | Example | Meaning |
| --- | --- | --- |
| New key name | `personal-2027` | Unused local profile name |
| Preset | `personal` | Explicit selection required |
| Name &lt;email&gt; | `Alice <alice@example.org>` | Public user ID (UID) |
| Primary validity | `2y` | Enter for two years, `0` for unlimited |
| Subkey validity | `1y` | Enter for one year |

### Separate Guix and personal keys

Run `create-key.sh` twice with different profile names. Select the preset separately from the name. Reassess the algorithms and migration plan by 2028.

| Preset | Primary [C] | Signing [S] | SSH [A] | Encryption [E] |
| --- | --- | --- | --- | --- |
| `guix` | RSA-4096 | RSA-4096 | None | None |
| `personal` (experimental) | P-521 | P-521 | P-521 | ML-KEM-1024 + P-521 |
| `custom` | Choose | Choose | Choose | Choose |

With `custom`, choose `rsa4096`, `nistp384`, `nistp521` or `curve25519` (alias `ed25519`) per role. Use `none` to omit a subkey or `hybrid` for encryption. An algorithm name as the preset applies it to all roles. The pinned Guix cannot authenticate P-384 or P-521 signatures.

> **Hold off on real personal keys.** The image pins GnuPG 2.5.21. [Later release notes](https://lists.gnupg.org/pipermail/gnupg-announce/2026q4/000518.html) describe fixes for protecting the Kyber component. Upgrade and retest before production use. Only encryption has a post-quantum component. Compatible YubiKey 5 OpenPGP signing and authentication slots can hold P-521 keys. Use a PC for hybrid decryption. Card transfer and hosted services remain untested.

For classical P-521 encryption, create a separate primary with `nistp521`. The scripts reject mixing classical and hybrid encryption subkeys on one primary. Never add a classical recipient for the same data as that recipient could decrypt it independently.

**Checkpoint** — Record the complete primary fingerprint separately. Wait for `Verified` and the backup generation name before choosing an export.

<a id="profiles"></a>

### Select a profile

![Separate profiles can share a UID. Restore one profile from a combined backup.](diagrams/profiles.svg)

A profile name is a local label. Use 1–32 ASCII letters, digits, hyphens or
underscores, starting with a letter or digit. Each primary gets its own
`keys/NAME/gnupg`. The reserved name `legacy` selects the original top-level
`gnupg` directory without moving it.

For existing keys, check the displayed primary fingerprint against your records
and select the profile by number. You never need to retype a fingerprint. Two keys
can have the same name and email address (UID). A UID alone cannot prove identity.

<a id="export"></a>

## 03 · Export files

![Share public.asc and id.pub. Take daily.asc only to your own computer.](diagrams/exports.svg)

Choose `daily` after creation to set up your everyday PC. Run `bash export-key.sh` to export again.

| Option | Output |
| --- | --- |
| `public` | OpenPGP public key in `public.asc` |
| `daily` | Public key in `public.asc` and all secret subkeys in `daily.asc` |
| `ssh` | SSH public key in `id.pub` |
| `skip` | No export |

**Only publish `public.asc` and `id.pub`.** Verify fingerprints through an
independent channel when exchanging public keys.

<a id="daily"></a>

## 04 · Set up your everyday PC

> **Connect only the transfer drive.** Keep `daily.asc` private. It contains secret subkeys.

### Import and check

Run these commands in the `export.*` directory on the transfer drive.

```sh
gpg --import public.asc daily.asc
gpg -K
```

![Example output with sec# for the primary and ssb for the secret subkeys](diagrams/check.svg)

Find the recorded primary fingerprint and check that its line starts with **`sec#`**. **Stop if it shows `sec`** and check whether the primary secret key is on this computer.

### Sign a Git commit

In each repository, substitute the full signing subkey fingerprint and retain the trailing `!`. For Guix channels use the `guix` signing subkey and its fingerprint in the channel authorization settings.

```sh
gpg --with-subkey-fingerprint -K
git config --local gpg.format openpgp
git config --local user.signingkey 'SIGNING_SUBKEY_FINGERPRINT!'
git commit -S
git verify-commit HEAD
```

### Check hybrid encryption

Use a test file and the full `ky1024_nistp521` subkey fingerprint. Stop on failure without falling back to classical encryption.

```sh
gpg --no-options --require-pqc-encryption -r 'ENCRYPTION_SUBKEY_FINGERPRINT!' -o sample.gpg -e sample
gpg -o recovered -d sample.gpg
cmp sample recovered
```

### Authenticate over SSH

Enable `enable-ssh-support` in gpg-agent and register the authentication subkey’s keygrip in `sshcontrol`. Compare the output below with `id.pub` from the `ssh` export.

```sh
export SSH_AUTH_SOCK="$(gpgconf --list-dirs agent-ssh-socket)"
ssh-add -L
```

<a id="backup"></a>

## 05 · Back up and recover

| Goal | Command | Expected result |
| --- | --- | --- |
| Save one profile | `bash backup-key.sh` | `Verified` and a generation name |
| Save every profile | `bash backup-key.sh --all` | `Verified set:` and an `all-…` name |
| Test a backup | `bash verify-backup.sh` | Temporary restore and checks succeed |
| Recover to a vault | `bash restore-key.sh` | Restored keys listed |

Use `all` to back up every profile in the vault. The `all-…` directory appears only after every profile passes verification. Automatic backups after creation or updates cover only the selected profile. Run the combined backup again to capture all current profiles.

If GnuPG reports an incorrect passphrase during export or verification, enter it again in pinentry. Only the failed step is retried. An incomplete export is discarded. If a key edit has already changed files, check the key with `list` before continuing.

**Keep the entire backup private.** Directories starting with `.pending.` are unverified. Checksums detect corruption.

![Stop if the test restore or fingerprint check fails. Verification alone requires no new vault.](diagrams/recovery.svg)

<details>
<summary>Text diagram for the console</summary>

```text
[Backup USB] Select a generation
        |
        v
[Restore and test in temporary storage] -- Failed --> Stop
        |
        v
[Compare with recorded primary fingerprint] -- Mismatch --> Stop
        |
        +-- verify-backup.sh --> Check complete
        |
        +-- restore-key.sh ----> [Unused profile name]
                                         |
                                         v
                                 Verify an old signature
                                 Decrypt an old message
```

</details>

<a id="verify"></a>

### Verify without the vault

1. Leave the vault disconnected, attach the backup drive and run `bash verify-backup.sh`.
2. Check the UTC timestamp and select the generation by number. For an `all-…` set, select one profile inside it. Earlier single-key backups also work.
3. Compare the temporarily restored primary fingerprint with your records. Stop on any failure or mismatch.

The revocation certificate is applied only to a disposable keyring. `Round trip skipped` means no encryption key was active. Signing is tested separately.

<a id="restore"></a>

### Recover a lost or damaged vault

1. Prepare the backup and a [destination vault](#initialize). The original vault can stay disconnected.
2. Run `bash restore-key.sh`. Select a generation and check the fingerprint as above.
3. Confirm the destination and choose an unused profile name. Existing profiles cannot be overwritten.
4. Verify an old signature and decrypt an earlier message. Repeat for each profile you need.

Restoring does not revoke lost keys. Address suspected [subkey compromise](#compromised) or [primary key compromise](#primary) separately.

<a id="maintenance"></a>

## 06 · Maintain and replace keys

<a id="renew"></a>

### Extend an expiry date

Run `bash renew-key.sh`. Choose the primary by number or enter space-separated subkey numbers, then specify the validity period from now. Renew an expired primary first.

<a id="rotate"></a>

### Add or rotate a subkey

![Test the replacement before retiring the old subkey. Revoke compromised subkeys immediately.](diagrams/rotation.svg)

> **Hybrid encryption rotation** — The pinned version fails to export secret keys with two hybrid encryption subkeys. The scripts refuse a second one even after expiry or revocation. [Replace the primary](#primary) and retain the old key for decryption.

1. Run `bash add-subkey.sh` and choose an algorithm and a purpose. Use `sign` for signing, `auth` for authentication or `encr` for encryption.
2. Distribute the replacement and test it on your everyday computer.
3. Run `bash revoke-subkey.sh`, select the old subkey and choose a reason. Recheck the target before typing `REVOKE`. Keep retired secret subkeys for decryption.

<a id="compromised"></a>

### Respond to a compromised subkey

> **Revocation is permanent.** Do not wait for a replacement. Run `bash revoke-subkey.sh`, select the compromised subkey by number, select reason `2`, check the target and type `REVOKE`.

Redistribute the updated public key. For SSH authentication, also remove the compromised key from the server’s `authorized_keys`.

<a id="primary"></a>

### Plan a primary key transition

While the old key is valid and secure, create the replacement and verify both backups. Connect the vault and transfer drives in the live system. Run `bash transition-key.sh`, check both primary fingerprints and the direction of the statement, then enter `y`. For a compromise, follow the revocation procedure instead.

Distribute the five files in `transition.*` on the transfer drive. Recipients should independently check both fingerprints and verify both signatures. Update Git and SSH settings. Retain old secret keys offline for historical decryption.

```sh
gpg --import old.asc new.asc
gpg --verify old.sig transition.txt
gpg --verify new.sig transition.txt
```

**If the old primary may be compromised**, re-establish identity independently of its signatures. `revoke-subkey.sh` only revokes subkeys.

<a id="passphrase"></a>

### Change a passphrase

Run `bash change-passphrase.sh` to change the secret key passphrase. Earlier backups, exported copies and LUKS passphrases remain unchanged.

<a id="finish"></a>

## 07 · Before shutdown

If a backup or export fails after an update, the vault still contains the changes. Check the key state and rerun `bash backup-key.sh` and `bash export-key.sh` as needed.

- [ ] Verify the backup of each changed key.
- [ ] Redistribute the public key after expiry or subkey changes. Refresh daily subkeys and SSH settings as needed.

1. If you are using the menu, enter `quit` at the `Action` prompt. `Closing drives...` marks the start of cleanup. Wait for the shell prompt to return.
2. Run `lsblk -o PATH,TYPE,FSTYPE,MOUNTPOINTS`. For each data USB drive, check that `MOUNTPOINTS` is empty and no child row has `TYPE` set to `crypt`. The `crypto_LUKS` label in `FSTYPE` remains visible after closing LUKS. If cleanup reported an error or a mount or mapping remains active, leave the drives connected and investigate before continuing.
3. Run these commands in order from the live system’s root shell.

   ```sh
   sync
   halt
   ```

4. Once the machine has powered off completely, remove all USB drives, including the boot drive.

**If you see `DO NOT UNPLUG` during shutdown**, leave the drives connected. Close any files open in other consoles and run `cd /` in those consoles. Cleanup retries automatically. At the retry prompt, press Enter to retry immediately. Ctrl+C has no effect during cleanup. Typing `LEAVE` stops retries with drives still open.

If you see `Already unlocked`, return to the original menu and enter `quit`. If that menu is gone, leave the drives connected, shut down the live system normally and boot again. Do not reinitialize the vault.

<a id="tests"></a>

## Automated tests for developers

![Boot again without the original vault. Restore from backup and check earlier signatures and ciphertext.](diagrams/vm.svg)

The VM creates a signature and ciphertext on the first boot. On the second boot,
it restores the keys without the original vault and checks both artifacts.

Run these commands at the repository root. `tests/run.sh` creates disposable
keys in a temporary directory under `/dev/shm`.

    guix shell bash coreutils gnupg gawk sed grep diffutils shellcheck git openssh python pinentry-tty -- bash tests/run.sh
    bash tests/image.sh
    iso=$(guix time-machine -C channels.scm -- system image -t iso9660 system.scm)
    guix shell python qemu dosfstools diffutils coreutils -- python3 tests/vm.py "$iso"

The VM initializes only disposable virtual USB drives. It uses no host keys or
physical disks. Check booting, USB detection, keyboard layout, and pinentry
display separately on the target hardware.
