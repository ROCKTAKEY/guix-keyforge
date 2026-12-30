# guix-keyforge

English | [日本語](README.ja.md)

A Guix System Live ISO for managing personal OpenPGP keys offline. Keep the
primary secret key offline and take only the subkeys you need for Git signing,
SSH authentication, and decryption to your everyday computer.

## Build and boot

![Build the ISO, disconnect Ethernet and Wi-Fi, then boot from USB](diagrams/boot.svg)

Run this command at the repository root on a machine with Guix. The first
build may need a network connection.

    guix time-machine -C channels.scm -- system image -t iso9660 system.scm

Before booting the ISO, unplug the network cable and disable wireless networking.
Log in as root at the console. Check the keyboard layout and the UTC clock.

    unset HISTFILE
    date -u
    cd /etc/keyforge/scripts
    lsblk -o PATH,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS

To correct the clock, run `date -u -s 'YYYY-MM-DD HH:MM:SS'`. Prompts are in
English and examples assume a US keyboard. Read this guide offline with
`less /etc/keyforge/README.md` or open the Japanese edition with
`less /etc/keyforge/README.ja.md`.

**Enter passphrases only when pinentry or cryptsetup prompts you.**
Avoid screen recording and shell tracing.

## Prepare the USB drives

![Keep the primary secret key in the vault and backup. Only the transfer drive goes to the everyday PC.](diagrams/drives.svg)

This example shows a `daily` export. Use a separate drive for each role to keep
the primary secret key off your everyday computer.

- Write the Live ISO to the boot drive.
- The vault holds the complete key set, including the primary secret key.
- Store the backup drive separately from the vault.
- Use a transfer drive to take keys to your everyday computer.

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

For each drive except the boot drive, prepare **a whole-disk LUKS volume with
an ext4 filesystem inside**. The scripts do not initialize drives. They reject
partitions and drives that are already unlocked.

Use trusted drives. Check the capacity, serial number, and UUID against your
records before retyping the device path shown on screen. Leave the drives
connected throughout the operation. Keep a separate record of the LUKS and
key passphrases so you can recover the keys if you lose a drive.

## Create and export keys

![The primary key certifies the signing, authentication, and decryption subkeys.](diagrams/keys.svg)

The primary key certifies the subkeys. Each subkey has its own purpose, so
you can replace a signing subkey without changing the SSH authentication key.

1. Have a vault and a backup drive ready. Run `bash create-key.sh`. Use a
   new profile name to add a primary key to an existing vault.
2. Enter the profile name, preset, name and email address, and validity periods.
   The default Curve25519 preset (`curve25519`) uses Ed25519 for certification [C],
   signing [S], and authentication [A], and cv25519 for encryption [E].
   The previous name `ed25519` is also accepted. For example, choose `0`
   (no expiry) for the primary and `3y` (three years) for the subkeys.
   The `rsa4096` preset uses RSA 4096 for all four keys. Choose a preset
   when adding a subkey too. Neither preset is post-quantum.
3. Record the full primary fingerprint separately. Wait for backup verification
   to finish.
4. Select an export option. To export again later, run `bash export-key.sh`.

| Option | Output |
| --- | --- |
| `public` | OpenPGP public key in `public.asc` |
| `daily` | Public key in `public.asc` and all secret subkeys in `daily.asc` |
| `ssh` | SSH public key in `id.pub` |
| `skip` | No export |

**Only publish `public.asc` and `id.pub`.** Verify fingerprints through an
independent channel when exchanging public keys.

### Manage multiple primary keys on one drive

![Separate profiles can share a UID. Restore one profile from a combined backup.](diagrams/profiles.svg)

A profile name is a local label. Use 1–32 ASCII letters, digits, hyphens or
underscores, starting with a letter or digit. Each primary gets its own
`keys/NAME/gnupg`. The reserved name `legacy` selects the original top-level
`gnupg` directory without moving it.

For existing keys, enter a profile name from the list. Compare the complete
primary fingerprint with your independent record before confirming. Two keys
can have the same name and email address (UID). A UID alone cannot prove identity.

**To replace a primary key**, create a new profile and export both public keys.
While the old signing subkey is still trusted, use it to sign a statement
containing both primary fingerprints and the transition date. Distribute it
with both public keys. Ask recipients to verify it with the previously trusted
key and check the new fingerprint through an independent channel. If the old
key may be compromised, re-establish identity independently of its signatures.
Update Git and SSH on your everyday PC. Keep the old keys for signature
verification and decryption.

## Set up your everyday computer

![Share public.asc and id.pub. Take daily.asc only to your own computer.](diagrams/exports.svg)

The file `daily.asc` contains secret subkeys even though it omits the primary
secret key. Never upload it alongside your public key.

Keep the vault and backup disconnected from this computer. In the directory
created by the `daily` export on the transfer drive, run the following commands.

    gpg --import public.asc daily.asc
    gpg -K

Check that the primary key line starts with `sec#`. In your Git repository,
replace `PRIMARY_FINGERPRINT` with the full fingerprint you recorded.

    git config user.signingkey PRIMARY_FINGERPRINT
    git commit -S
    git verify-commit HEAD

For SSH, enable `enable-ssh-support` in gpg-agent and add the authentication
subkey's keygrip to `sshcontrol`. Run
`export SSH_AUTH_SOCK="$(gpgconf --list-dirs agent-ssh-socket)"` and compare
the output of `ssh-add -L` with `id.pub`.

## Back up and restore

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

- Run `bash backup-key.sh --all`, review the list and type `ALL`. A directory
  named `all-TIMESTAMP-ID` appears once all profiles pass restore checks. To
  verify or restore one member, enter the directory name and then select the
  profile inside it. Earlier single-key backups still work.
- `bash backup-key.sh` and automatic backups after creation or updates save
  only the selected profile. Run `bash backup-key.sh --all` again for a fresh complete set.
  Keep the entire
  directory private because it contains secret keys. Directories starting with
  `.pending.` have not completed verification. Checksums detect corruption.
- Run `bash verify-backup.sh` with the vault disconnected. Enter the directory
  name of a generation to restore it temporarily. If both signing and encryption
  keys are usable, the script also tests signing and decryption. It applies the
  revocation certificate only in a disposable keyring.
- `bash restore-key.sh` performs the same checks before restoring under a new
  profile name in the vault. Existing profiles cannot be overwritten. Compare the fingerprint with your records, verify an old
  signature, and decrypt a previously encrypted file.

## Renew keys, manage subkeys, and shut down

![Test the replacement before retiring the old subkey. Revoke compromised subkeys immediately.](diagrams/rotation.svg)

- Run `bash renew-key.sh` with one primary fingerprint or a space-separated
  list of subkey fingerprints at the prompt. Renew an expired primary key first.
- Run `bash add-subkey.sh` to add a signing (`sign`), authentication (`auth`),
  or encryption (`encr`) subkey.
- For a planned rotation, distribute and test the replacement before revoking
  the old subkey with `bash revoke-subkey.sh`. If a subkey is compromised,
  revoke it immediately with reason `2`. **Revocation is permanent.** Retain old
  secret subkeys to decrypt past messages.
- Redistribute the updated public key. Refresh the subkeys on your everyday
  computer and the server's `authorized_keys` as needed.
- Run `bash change-passphrase.sh` to change the secret key passphrase. Earlier
  backups, exported copies, and LUKS passphrases remain unchanged.

If a backup or export fails after an update, the changes remain in the vault.
Check the key state, then run `bash backup-key.sh` and `bash export-key.sh`.
Use `lsblk` to confirm the data drives are unmounted and their LUKS mappings
are closed. Remove the data drives and run `poweroff`.

## Automated tests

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
