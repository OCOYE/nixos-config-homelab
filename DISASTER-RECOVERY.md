# Disaster Recovery Runbook

This document describes how to recover the NixOS configuration and persistent application data for this homelab after a system-disk failure or migration to replacement hardware.

It is a recovery procedure, not a bootable system image. The NixOS configuration is stored in Git, while Restic stores persistent data in Google Drive through Rclone. SOPS encrypts the Restic password and Rclone configuration; the Age private key is kept separately in Bitwarden.

## Recovery scope and limitations

The current Restic job backs up these host paths:

- `/var/lib`
- `/var/local`

Configured exclusions apply (including cache and temporary files). The repository is **not** a full-disk image and does not contain the boot partition, a complete NixOS installation, the host's generated hardware configuration, or the user's entire home directory.

The NixOS configuration is recovered from Git. A new machine must generate its own `hardware-configuration.nix`; do not reuse the old machine's hardware file on different hardware. The Age private key must be recovered separately from Bitwarden.

A full clean-machine boot was not completed in the VM test because the host did not have enough memory for a stable VM. File-level recovery was tested: a Restic snapshot was restored, the OxiBooru PostgreSQL data directory was started successfully with PostgreSQL 16, and the database reported 31 tables. The final backup and repository check also completed successfully. Therefore, data recovery is validated, but a complete bare-metal rebuild on replacement hardware is not yet an end-to-end tested procedure.

## Recovery prerequisites

Before starting, make sure you have:

- A replacement x86_64 machine with a working network connection and enough disk space for the NixOS installation and restored data.
- Access to the Git repository: `git@github.com:OCOYE/nixos-config-homelab.git`.
- Access to Bitwarden and the Age identity used by SOPS.
- Access to the Google Drive account used by the Rclone configuration.
- The disk layout and boot mode (UEFI/BIOS) appropriate for the replacement machine.

Do not publish or paste the Age private key, Restic password, or decrypted Rclone configuration into Git, tickets, chat, or logs.

## 1. Install NixOS on the replacement machine

1. Install NixOS for the target machine using the official NixOS installation instructions and a disk layout appropriate for that hardware.
2. Create the `homelab` user. The current configuration expects the Age key at `/home/homelab/.config/sops/age/keys.txt`.
3. Complete the initial installation and boot into the installed NixOS system.

The repository currently targets `x86_64-linux`. Keep the existing `system.stateVersion` value (`26.05`) unchanged during recovery; it describes the original installation's compatibility baseline and should not be changed just because the machine is new.

## 2. Restore the configuration from Git

As the `homelab` user:

```bash
git clone git@github.com:OCOYE/nixos-config-homelab.git ~/nixos-config
cd ~/nixos-config
```

Generate the hardware configuration on the replacement machine during installation. Copy that machine's generated file into the repository, replacing the old host-specific file:

```bash
sudo cp /etc/nixos/hardware-configuration.nix ./hardware-configuration.nix
```

Review the file before continuing:

```bash
sed -n '1,240p' ./hardware-configuration.nix
```

Do not copy the old machine's `hardware-configuration.nix` to a different machine. It may contain device identifiers, filesystems, kernel modules, or boot settings that are specific to the failed host.

## 3. Restore the Age identity

Retrieve the Age private key from Bitwarden and place it at the path expected by the NixOS configuration:

```bash
mkdir -p ~/.config/sops/age
chmod 700 ~/.config/sops/age
# Place the recovered Age private key at:
# ~/.config/sops/age/keys.txt
chmod 600 ~/.config/sops/age/keys.txt
```

Never commit `keys.txt` to Git. The private key is required to decrypt `secrets/secrets.yaml` and `secrets/rclone.conf.enc`.

## 4. Prepare the Restic credentials

Enter a temporary Nix shell with the tools needed for recovery:

```bash
nix shell nixpkgs#sops nixpkgs#restic nixpkgs#rclone
```

Run the following commands from the repository root. They decrypt the Restic password and Rclone configuration into a private temporary directory. The decrypted files are not written into the repository.

```bash
umask 077
export DR_SECRETS_DIR="$(mktemp -d)"
chmod 700 "$DR_SECRETS_DIR"

sops --decrypt --extract '["restic_password"]' secrets/secrets.yaml \
  > "$DR_SECRETS_DIR/restic-password"
sops --decrypt secrets/rclone.conf.enc \
  > "$DR_SECRETS_DIR/rclone.conf"
chmod 600 "$DR_SECRETS_DIR/restic-password" "$DR_SECRETS_DIR/rclone.conf"

export RESTIC_REPOSITORY='rclone:gdrive:Homelab_NixOS_Backups/Restic_Repository'
```

List the available snapshots:

```bash
sudo env \
  RESTIC_PASSWORD_FILE="$DR_SECRETS_DIR/restic-password" \
  RCLONE_CONFIG="$DR_SECRETS_DIR/rclone.conf" \
  restic -r "$RESTIC_REPOSITORY" snapshots
```

Check repository integrity before restoring:

```bash
sudo env \
  RESTIC_PASSWORD_FILE="$DR_SECRETS_DIR/restic-password" \
  RCLONE_CONFIG="$DR_SECRETS_DIR/rclone.conf" \
  restic -r "$RESTIC_REPOSITORY" check
```

For a deeper, slower read of the stored data, use `check --read-data` instead of `check` when time and bandwidth allow.

## 5. Restore the backup to a staging directory

Restore to a temporary location first. Do not restore `/var/lib` or `/var/local` directly over a running system.

```bash
export RESTORE_DIR="$HOME/restic-restore-$(date +%F)"
mkdir -p "$RESTORE_DIR"

sudo env \
  RESTIC_PASSWORD_FILE="$DR_SECRETS_DIR/restic-password" \
  RCLONE_CONFIG="$DR_SECRETS_DIR/rclone.conf" \
  restic -r "$RESTIC_REPOSITORY" restore latest --target "$RESTORE_DIR"
```

Use a specific snapshot ID instead of `latest` when recovering to a known point in time. The restore tree will contain paths such as:

```text
$RESTORE_DIR/
└── var/
    ├── lib/
    └── local/
```

Inspect the recovered directories and identify which service owns each path before copying anything into the live filesystem:

```bash
sudo find "$RESTORE_DIR/var/lib" "$RESTORE_DIR/var/local" \
  -mindepth 1 -maxdepth 3 -print 2>/dev/null | sort
```

Restore only the persistent directories required by the services being recovered. Do not blindly replace all of `/var/lib`; it can contain state belonging to the newly installed operating system and packages.

## 6. Restore OxiBooru data

The OxiBooru persistent paths in the current configuration are:

- `/var/local/oxibooru/data` — application/media data.
- `/var/local/oxibooru/sql` — PostgreSQL data directory.

On a fresh replacement system, make sure the OxiBooru containers are stopped before copying the restored data. If the NixOS configuration has already been activated, stop the target:

```bash
sudo systemctl stop docker-compose-oxibooru-root.target
```

Create the destination and copy the recovered directory while preserving ownership and permissions:

```bash
sudo mkdir -p /var/local/oxibooru
sudo cp -a "$RESTORE_DIR/var/local/oxibooru/." /var/local/oxibooru/
```

For the currently tested `postgres:16-alpine` image, the PostgreSQL account used UID/GID `70`. Confirm the account inside the image before applying ownership changes, especially if the PostgreSQL image or major version has changed:

```bash
docker run --rm --entrypoint id postgres:16-alpine postgres
```

If the output confirms UID/GID `70`, the tested ownership and permission repair is:

```bash
sudo chown -R 70:70 /var/local/oxibooru/sql
sudo chmod 700 /var/local/oxibooru/sql
```

Do not apply that numeric ownership blindly after changing the database image. Use the UID/GID reported by the PostgreSQL image instead.

Other persistent service data under `/var/lib` or `/var/local` should be restored in the same way: stop the owning service, copy only its required directory from the staging tree, preserve metadata, and then start the service after its configuration is active.

## 7. Activate the NixOS configuration

Once the correct hardware configuration and required persistent data are in place, activate the flake:

```bash
sudo nixos-rebuild switch --flake .#homelab
```

The Age identity must be in place before activation so `sops-nix` can decrypt the configured secrets. After activation, confirm the runtime secrets exist:

```bash
sudo test -s /run/secrets/restic-password
sudo test -s /run/secrets/rclone-config
```

Start the OxiBooru target if it is not already running:

```bash
sudo systemctl start docker-compose-oxibooru-root.target
docker ps
```

Check PostgreSQL readiness:

```bash
docker exec oxibooru-sql pg_isready -U oxi -d oxi
```

Then verify the application through its configured hostname and check service logs if needed:

```bash
docker logs --tail 100 oxibooru-sql
docker logs --tail 100 oxibooru-server
docker logs --tail 100 oxibooru-client
```

## 8. Clean up temporary recovery credentials

After the restore and validation are complete, remove the decrypted temporary credentials:

```bash
rm -rf "$DR_SECRETS_DIR"
unset DR_SECRETS_DIR RESTIC_REPOSITORY RESTORE_DIR
```

Keep the Age private key in its protected location. Do not delete the only available copy in Bitwarden.

## Routine backup and verification

The configured Restic systemd service runs on a daily timer at 19:00 and applies the configured retention policy:

- 7 daily snapshots
- 4 weekly snapshots
- 12 monthly snapshots
- 2 yearly snapshots

To trigger a backup manually on a functioning host:

```bash
sudo systemctl start restic-backups-homelab.service
sudo systemctl status restic-backups-homelab.service
```

The service stops the OxiBooru Docker target before the backup and starts it again afterward. Confirm that the service finished successfully and that the containers are running:

```bash
docker ps
```

Check the repository using the secrets activated by `sops-nix`:

```bash
sudo env \
  RESTIC_PASSWORD_FILE=/run/secrets/restic-password \
  RCLONE_CONFIG=/run/secrets/rclone-config \
  restic -r rclone:gdrive:Homelab_NixOS_Backups/Restic_Repository check
```

## Last recorded validation

On 2026-12-29:

- The final backup saved snapshot `e00306f4`.
- The backup processed approximately 7.3 GiB and completed successfully.
- The Restic repository check completed with `no errors were found` and reported 3 snapshots.
- The OxiBooru Docker target was started again after the backup; the client, server, and PostgreSQL containers were running.
- A prior file-restore test successfully started the restored PostgreSQL 16 data directory and confirmed 31 tables.

Update this section after future recovery drills. A successful repository check does not replace a periodic restore test.
