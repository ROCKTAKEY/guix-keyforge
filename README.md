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

Prepare each data drive as a whole-disk LUKS volume with ext4 inside. The scripts do not initialize drives. They reject partitions and already unlocked volumes.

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
guix time-machine -C channels.scm -- system image -t iso9660 system.scm
```

Write the resulting ISO to the boot USB. Disconnect the vault and backup first to avoid overwriting them.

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
- Use trusted drives. Match the capacity, serial number and UUID against your records before retyping the device path. Leave drives connected during operations.

> **Passphrases**
> Enter them only at pinentry or cryptsetup prompts. Avoid screen recording and shell tracing. Keep an independent record of LUKS and key passphrases in case you lose a drive.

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
| New key name | `personal-2030` | Unused local profile name |
| Preset | `curve25519` | Press Enter for the configuration above |
| Name &lt;email&gt; | `Alice <alice@example.org>` | Public user ID (UID) |
| Primary validity | `0` | No expiry for the primary |
| Subkey validity | `3y` | Subkeys valid for three years |

The default `curve25519` preset uses Ed25519 for certification, signing and authentication, and cv25519 for encryption. The alias `ed25519` selects the same preset. Choose `rsa4096` for RSA 4096 throughout. Both presets are available when adding subkeys. Neither is post-quantum.

**Checkpoint** — Record the complete primary fingerprint separately. Wait for `Verified` and the backup generation name before choosing an export.

<a id="profiles"></a>

### Select a profile

![Separate profiles can share a UID. Restore one profile from a combined backup.](diagrams/profiles.svg)

A profile name is a local label. Use 1–32 ASCII letters, digits, hyphens or
underscores, starting with a letter or digit. Each primary gets its own
`keys/NAME/gnupg`. The reserved name `legacy` selects the original top-level
`gnupg` directory without moving it.

For existing keys, enter a profile name from the list. Compare the complete
primary fingerprint with your independent record before confirming. Two keys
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

In your repository, replace `PRIMARY_FINGERPRINT` with the primary fingerprint you recorded.

```sh
git config user.signingkey PRIMARY_FINGERPRINT
git commit -S
git verify-commit HEAD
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

For a combined backup, review the list and type `ALL`. The `all-…` directory appears only after every profile passes verification. Automatic backups after creation or updates cover only the selected profile. Run the combined backup again to capture all current profiles.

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
2. Check the UTC timestamp and enter the generation directory name. For an `all-…` set, select one profile inside it. Earlier single-key backups also work.
3. Compare the temporarily restored primary fingerprint with your records. Stop on any failure or mismatch.

The revocation certificate is applied only to a disposable keyring. `Round trip skipped` means the signing and decryption test could not run because the required keys were not both active.

<a id="restore"></a>

### Recover a lost or damaged vault

1. Prepare the backup and a [destination vault](#start). The original vault can stay disconnected.
2. Run `bash restore-key.sh`. Select a generation and check the fingerprint as above.
3. Confirm the destination and choose an unused profile name. Existing profiles cannot be overwritten.
4. Verify an old signature and decrypt an earlier message. Repeat for each profile you need.

Restoring does not revoke lost keys. Address suspected [subkey compromise](#compromised) or [primary key compromise](#primary) separately.

<a id="maintenance"></a>

## 06 · Maintain and replace keys

<a id="renew"></a>

### Extend an expiry date

Run `bash renew-key.sh`. Enter one primary fingerprint or a space-separated list of subkey fingerprints, then specify the validity period from now. Renew an expired primary first.

<a id="rotate"></a>

### Add or rotate a subkey

![Test the replacement before retiring the old subkey. Revoke compromised subkeys immediately.](diagrams/rotation.svg)

1. Run `bash add-subkey.sh` and choose a preset and a purpose. Use `sign` for signing, `auth` for authentication or `encr` for encryption.
2. Distribute the replacement and test it on your everyday computer.
3. Run `bash revoke-subkey.sh`, select the old subkey and choose a reason. Recheck the target before typing `REVOKE`. Keep retired secret subkeys for decryption.

<a id="compromised"></a>

### Respond to a compromised subkey

> **Revocation is permanent.** Do not wait for a replacement. Run `bash revoke-subkey.sh`, supply the compromised subkey fingerprint, select reason `2`, check the target and type `REVOKE`.

Redistribute the updated public key. For SSH authentication, also remove the compromised key from the server’s `authorized_keys`.

<a id="primary"></a>

### Replace a primary key

1. Create a new profile and export both public keys.
2. If the old key is still trusted, use its signing subkey to sign a statement listing both primary fingerprints and the transition date. Distribute it with both public keys.
3. Ask recipients to verify the signature with the previously trusted key and check the new fingerprint through an independent channel.
4. Update Git and SSH on your everyday computer. Keep the old public key for signature verification. Store retired secret decryption subkeys offline.

**If the old primary may be compromised**, re-establish identity independently of its signatures. `revoke-subkey.sh` only revokes subkeys.

<a id="passphrase"></a>

### Change a passphrase

Run `bash change-passphrase.sh` to change the secret key passphrase. Earlier backups, exported copies and LUKS passphrases remain unchanged.

<a id="finish"></a>

## 07 · Before shutdown

If a backup or export fails after an update, the vault still contains the changes. Check the key state and rerun `bash backup-key.sh` and `bash export-key.sh` as needed.

- [ ] Verify the backup of each changed key.
- [ ] Redistribute the public key after expiry or subkey changes. Refresh daily subkeys and SSH settings as needed.
- [ ] Check `lsblk` for unmounted data drives and closed LUKS mappings.

Remove the data drives and run `poweroff`.

<a id="tests"></a>

## Automated tests for developers

![Boot again without the original vault. Restore from backup and check earlier signatures and ciphertext.](diagrams/vm.svg)

The VM creates a signature and ciphertext on the first boot. On the second boot,
it restores the keys without the original vault and checks both artifacts.

Run these commands at the repository root. `tests/run.sh` creates disposable
keys in a temporary directory under `/dev/shm`.

    guix shell bash coreutils gnupg gawk sed grep diffutils shellcheck git openssh -- bash tests/run.sh
    bash tests/image.sh
    iso=$(guix time-machine -C channels.scm -- system image -t iso9660 system.scm)
    guix shell python qemu -- python3 tests/vm.py "$iso"

The VM initializes only blank virtual USB drives. It uses no host keys or
physical disks. Check booting, USB detection, keyboard layout, and pinentry
display separately on the target hardware.
