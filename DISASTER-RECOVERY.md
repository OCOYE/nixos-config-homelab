# Disaster Recovery Runbook

This document describes how to recover the NixOS configuration and persistent application data for this homelab after a system-disk failure or migration to replacement hardware.

It is a recovery procedure, not a bootable system image. The NixOS configuration is stored in Git, while Restic stores persistent data in Google Drive through Rclone. SOPS encrypts the Restic password and Rclone configuration; the Age private key is kept separately in Bitwarden.

## Recovery scope and limitations

The current Restic job backs up these host paths:

- `/var/lib`
- `/var/local`
- the configured native database dump directory, when a native database backup service is enabled.

The current exclusions are:

- `/var/cache`, `*.tmp`, and `*.log`.
- `/var/lib/docker/overlay2`, `/var/lib/docker/image`, and `/var/lib/docker/buildkit`.
- `/var/lib/containers/storage/overlay`, `/var/lib/containers/storage/overlay-images`, `/var/lib/containers/storage/overlay-layers`, `/var/lib/containers/storage/tmp`, and `/var/lib/containers/storage/cache`.
- `/var/lib/postgresql`.

This has several recovery implications:

- Podman/Docker image layers, image metadata, and BuildKit cache are not backed up. Container definitions and image references come from Git; pull or rebuild those images after recovery. User-uploaded application files under `/var/local` are not excluded by these paths.
- **Podman named volumes are backed up**: `/var/lib/containers/storage/volumes` is intentionally not excluded, so persistent data stored in named volumes (for example under `/var/lib/containers/storage/volumes/<name>/_data`) is included in the snapshot.
- Native database data directories excluded from the backup are not restored as raw files. When a native database backup service is configured, `modules/backup.nix` adds its dump directory to the Restic paths and the prepare hook ensures a fresh logical dump exists before the backup starts.
- Containerized database data stored under `/var/local` or in a named volume remains part of the backup and is restored as ordinary persistent data.

Configured exclusions apply, so the repository is **not** a full-disk image. It does not contain the boot partition, a complete NixOS installation, the host's generated hardware configuration, or the user's entire home directory. The `docker-backup.sh` prepare/cleanup hooks stop and restart:
- container units in an active or transitioning state (`podman-*.service` and `docker-*.service`, excluding helper units such as `podman-network-*`, `podman-build-*`, `podman-prune`, `podman-auto-update`, `podman-clean-transient`, `podman-restart`, `docker-network-*`, and `docker-build-*`);
- legacy Compose targets `podman-compose-*-root.target` and `docker-compose-*-root.target`;
- the native services listed in `nativeBackupUnits` in `modules/backup.nix`, which hold state under `/var/lib`.

The NixOS configuration is recovered from Git. A new machine must generate its own `hardware-configuration.nix`; do not reuse the old machine's hardware file on different hardware. The Age private key must be recovered separately from Bitwarden.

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
nix shell nixpkgs#sops nixpkgs#restic nixpkgs#rclone nixpkgs#gzip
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
    ├── local/
    └── backup/           # only when a native database dump directory is configured
        └── <database>/
```

Inspect the recovered directories and identify which service owns each path before copying anything into the live filesystem:

```bash
sudo find "$RESTORE_DIR/var" \
  -mindepth 1 -maxdepth 4 -print 2>/dev/null | sort
```

Restore only the persistent directories required by the services being recovered. Do not blindly replace all of `/var/lib`; it can contain state belonging to the newly installed operating system and packages.

## 6. Restore persistent data for all services

The backup contains service state found under `/var/lib` and `/var/local`, plus any configured native database dump directory. Restore each service's persistent data to its original path. The backup does not contain container image layers or excluded raw database data directories; Podman named volumes under `/var/lib/containers/storage/volumes` are included.

### 6.1. Identify each service's persistent directories

List the directories present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var" \
  -mindepth 1 -maxdepth 4 -type d -print 2>/dev/null | sort
```

Use the NixOS configuration to map each directory to the service that owns it. From the repository root, search for paths and service state declarations:

```bash
grep -RInE '/var/lib|/var/local|/var/backup|StateDirectory|stateDir|dataDir|volumes:' . \
  --exclude-dir=.git
```

Check both conventional service directories under `/var/lib` and bind-mounted application data under `/var/local`. A service that has no persistent directory in the snapshot may be stateless or may store its data elsewhere; do not assume its data is present just because its configuration is in Git. Also check for configured exclusions before deciding that a missing path is an error.

### 6.2. Stop services before replacing their data

Do not copy files into a live database or application data directory. On a replacement host where services have not started yet, keep them stopped until the restore is complete.

List the active container units and Compose targets before stopping anything:

```bash
mapfile -t container_units < <(
  systemctl list-units --type=service --all --no-legend --plain \
    'podman-*.service' 'docker-*.service' |
  awk '{print $1}' |
  grep -Ev '^(podman-(network|build)-.*|podman-(prune|auto-update|clean-transient|restart)\.service|docker-(network|build)-.*)$'
)

mapfile -t compose_targets < <(
  systemctl list-units --type=target --state=active --no-legend --plain \
    'podman-compose-*-root.target' 'docker-compose-*-root.target' |
  awk '{print $1}'
)

printf '%s\n' "${compose_targets[@]}" "${container_units[@]}"
```

Stop all discovered Compose targets and container services:

```bash
for unit in "${compose_targets[@]}" "${container_units[@]}"; do
  [[ -n "$unit" ]] || continue
  sudo systemctl stop "$unit"
done
```

Do not stop Podman helper units such as `podman-network-*`, `podman-build-*`, `podman-prune`, `podman-auto-update`, `podman-clean-transient`, or `podman-restart`.

Also stop any native systemd service whose persistent directory you are about to replace. Use the unit names found in the NixOS configuration, for example:

```bash
sudo systemctl stop <service>.service
```

The `docker-backup.sh` prepare hook performs this same kind of quiescing during normal backups: it stops active or transitioning `podman-*.service` and `docker-*.service` units (excluding helper units), active legacy Compose targets, and the native services listed in `nativeBackupUnits`. The cleanup hook restarts the recorded units and verifies that they are active again. Do not stop unrelated system services or the entire system just to restore application data.

### 6.3. Restore ordinary service data directories

Restore only the directories identified in step 6.1. Copy the contents from the staging tree into the matching live path, preserving file metadata:

```bash
# Example for a service whose persistent state is /var/lib/<service>:
sudo mkdir -p /var/lib/<service>
sudo cp -a "$RESTORE_DIR/var/lib/<service>/." /var/lib/<service>/

# Example for an application whose data is stored in /var/local/<service>:
sudo mkdir -p /var/local/<service>
sudo cp -a "$RESTORE_DIR/var/local/<service>/." /var/local/<service>/
```

Replace `<service>` with the real directory name. Repeat the appropriate copy for every persistent service directory you intend to recover. Do not copy the entire `/var/lib` or `/var/local` tree over the new installation: those roots may contain state created by the replacement NixOS system, and blindly merging everything can overwrite or mix incompatible system state.

After copying, inspect ownership and permissions:

```bash
sudo stat -c '%U:%G (%u:%g) mode=%a %n' /var/lib/<service> /var/local/<service> 2>/dev/null
```

Compare the recovered numeric UID/GID with the service account configured on the replacement host (`id <user>`) or, for containers, with the account inside the exact image being deployed. `cp -a` preserves the old ownership; it does not guarantee that those IDs are correct on different hardware or after a configuration/image change. Correct ownership only when you have confirmed the expected user and group. Do not apply a blanket `chown` to all restored paths.

### 6.4. Restore Podman named volumes

Named volumes are stored under `/var/lib/containers/storage/volumes/<volume>/_data` and are included in the backup. List the volumes present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var/lib/containers/storage/volumes" \
  -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort
```

For each volume that belongs to a service being recovered, make sure the volume exists on the replacement host and copy its restored contents:

```bash
sudo podman volume inspect <volume> >/dev/null 2>&1 || sudo podman volume create <volume>
sudo mkdir -p "/var/lib/containers/storage/volumes/<volume>/_data"
sudo cp -a "$RESTORE_DIR/var/lib/containers/storage/volumes/<volume>/_data/." \
  "/var/lib/containers/storage/volumes/<volume>/_data/"
```

Replace `<volume>` with the real volume name. Confirm the expected ownership for the configured container image before changing permissions; do not apply a blanket `chown`. Stop the containers that use the volume before restoring it, as described in step 6.2.

### 6.5. Restore native database dump files (when configured)

When a native database backup service is configured, `modules/backup.nix` adds its configured dump directory to the Restic paths and the prepare hook ensures a fresh logical dump exists before the backup starts. The restored snapshot may therefore contain dump files under the configured dump directory (by default under `/var/backup/`).

Check which dump files are present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var/backup" -type f -printf '%p %s bytes\n' 2>/dev/null | sort
```

If the configured dump directory exists and contains the expected dump, copy it to the same location on the replacement host, preserving ownership and permissions:

```bash
sudo mkdir -p <dump-directory>
sudo cp -a "$RESTORE_DIR/<dump-directory>/." <dump-directory>/
```

Replace `<dump-directory>` with the path configured in `modules/backup.nix`. The dump is imported after the NixOS configuration is activated and the database service is running; see step 7. Do not copy a logical dump into the database's raw data directory. That directory is intentionally excluded and should be initialized by NixOS on the replacement host.

## 7. Activate the NixOS configuration and start services

Once the correct hardware configuration and file-based service data are in place, activate the flake:

```bash
sudo nixos-rebuild switch --flake .#homelab
```

The Age identity must be in place before activation so `sops-nix` can decrypt the configured secrets. After activation, confirm the runtime secrets exist:

```bash
sudo test -s /run/secrets/restic-password
sudo test -s /run/secrets/rclone-config
```

Check for failed systemd units:

```bash
sudo systemctl --failed
```

### 7.1. Import native database dumps, if applicable

This step applies only when a native database service is configured and the restored snapshot contains its dump files under the configured dump directory. Keep applications that depend on the database stopped until the import has completed.

Confirm that the database version on the replacement host is compatible with the version that produced the dump, then start the database service and import the dump using the database engine's documented restore procedure. Run the import against a fresh/empty database instance, not on top of existing data that you need to preserve.

### 7.2. Start the recovered application services

NixOS may start enabled units during activation. Before starting anything manually, check what is already active and what failed:

```bash
sudo systemctl --failed
systemctl list-unit-files --type=target 'podman-compose-*-root.target' 'docker-compose-*-root.target'
sudo podman ps -a
```

Discover all container units and Compose targets on the host:

```bash
mapfile -t container_units < <(
  systemctl list-units --type=service --all --no-legend --plain \
    'podman-*.service' 'docker-*.service' |
  awk '{print $1}' |
  grep -Ev '^(podman-(network|build)-.*|podman-(prune|auto-update|clean-transient|restart)\.service|docker-(network|build)-.*)$'
)

mapfile -t compose_targets < <(
  systemctl list-unit-files --type=target --no-legend --plain \
    'podman-compose-*-root.target' 'docker-compose-*-root.target' |
  awk '{print $1}'
)
```

Start the Compose targets and container units that should be running on this host:

```bash
for unit in "${compose_targets[@]}" "${container_units[@]}"; do
  [[ -n "$unit" ]] || continue
  sudo systemctl start "$unit"
done
```

Start native application services after their data and any required databases have been restored:

```bash
sudo systemctl start <service>.service
sudo systemctl status <service>.service
sudo journalctl -u <service>.service -b --no-pager -n 100
```

Inspect container logs for any container unit that fails to start:

```bash
sudo journalctl -u <container-unit>.service -b --no-pager -n 100
sudo podman logs --tail 100 <container>
```

Verify each recovered application through its configured hostname or local endpoint. Also confirm that any container images excluded from the backup have been pulled or rebuilt successfully.

## 8. Clean up temporary recovery credentials

After the restore and validation are complete, remove the decrypted temporary credentials:

```bash
rm -rf "$DR_SECRETS_DIR"
unset DR_SECRETS_DIR RESTIC_REPOSITORY RESTORE_DIR
```

Keep the Age private key in its protected location. Do not delete the only available copy in Bitwarden.

## Routine backup and verification

The configured Restic systemd service runs daily at **17:20** and applies the configured retention policy:

- 7 daily snapshots
- 4 weekly snapshots
- 12 monthly snapshots
- 2 yearly snapshots

When a native database backup service is configured, `modules/backup.nix` also enables it and schedules it as a fallback. The Restic prepare hook starts the database backup service explicitly and verifies that the resulting dump is non-empty and recent before Restic begins. The hook assumes the configured default dump layout; changing the database backup configuration requires updating `backup.nix`.

To trigger the Restic backup manually:

```bash
sudo systemctl start restic-backups-homelab.service
sudo systemctl status restic-backups-homelab.service
```

If a native database backup service is configured, trigger it first and verify it completed successfully, or rely on the prepare hook which does this automatically before Restic starts.

The `docker-backup.sh` prepare hook stops container units in an active or transitioning state (`podman-*.service` and `docker-*.service`, excluding helper units), active legacy Compose targets, and the native services listed in `nativeBackupUnits` in `modules/backup.nix`; the cleanup hook restarts the recorded units and verifies they are active again, keeping the state file for retry if recovery is incomplete. Native services that store state under `/var/lib` or `/var/local` must be added to `nativeBackupUnits`; otherwise their files may be copied while the service is running.

After the Restic run, confirm that the service completed successfully and that the expected containers are running:

```bash
sudo podman ps
```

Check the repository using the secrets activated by `sops-nix`:

```bash
sudo env \
  RESTIC_PASSWORD_FILE=/run/secrets/restic-password \
  RCLONE_CONFIG=/run/secrets/rclone-config \
  restic -r rclone:gdrive:Homelab_NixOS_Backups/Restic_Repository check
```

When a native database backup service is enabled, also confirm that the dump exists and is non-empty in the configured dump directory.

## Last recorded validation

On 2026-12-29, in the earlier Docker Compose-era configuration and before the Podman migration and `backup.nix` changes documented above:

- Snapshot `e00306f4` was saved successfully; the backup processed approximately 7.3 GiB.
- The Restic repository check completed with `no errors were found` and reported 3 snapshots.
- The active Docker Compose targets were started again after the backup (in that earlier configuration), and the restored containers were running.
- A file-restore test successfully started a restored database data directory and confirmed that its tables were present.

The validation above applies to that earlier Docker Compose-era configuration. The Podman migration, the database dump ordering/check, the container-aware and native-service hooks, the refined exclusions, and Podman named-volume inclusion must be verified with a fresh backup and restore check. In particular, confirm that container targets and containers are stopped and restarted correctly, that configured database dumps appear in the new Restic snapshot when enabled, and that named volumes under `/var/lib/containers/storage/volumes` are present and can be restored.

Update this section after future recovery drills. A successful repository check does not replace a periodic restore test.
