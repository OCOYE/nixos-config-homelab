# Disaster Recovery Runbook

This document describes how to recover the NixOS configuration and persistent application data for this homelab after a system-disk failure or migration to replacement hardware.

It is a recovery procedure, not a bootable system image. The NixOS configuration is stored in Git, while Restic stores persistent data in Google Drive through Rclone. SOPS encrypts the Restic password and Rclone configuration; the Age private key is kept separately in Bitwarden.

## Recovery scope and limitations

The current Restic job backs up these host paths:

- `/var/lib`
- `/var/local`
- the configured `services.postgresqlBackup.location` (default `/var/backup/postgresql`) — only when `services.postgresql.enable` is enabled.

The current exclusions are:

- `/var/cache`, `*.tmp`, and `*.log`.
- `/var/lib/docker/overlay2`, `/var/lib/docker/image`, and `/var/lib/docker/buildkit`.
- `/var/lib/containers/storage/overlay`, `/var/lib/containers/storage/overlay-images`, `/var/lib/containers/storage/overlay-layers`, `/var/lib/containers/storage/tmp`, and `/var/lib/containers/storage/cache`.
- `/var/lib/postgresql`.

This has several recovery implications:

- Podman/Docker image layers, image metadata, and BuildKit cache are not backed up. Container definitions and image references come from Git; pull or rebuild those images after recovery. User-uploaded application files under `/var/local` are not excluded by these paths.
- **Podman named volumes are backed up**: `/var/lib/containers/storage/volumes` is intentionally not excluded, so persistent data stored in named volumes (for example under `/var/lib/containers/storage/volumes/<name>/_data`) is included in the snapshot.
- The native NixOS PostgreSQL data directory under `/var/lib/postgresql` is not backed up as raw files. When `services.postgresql.enable` is true, the Restic prepare hook runs `postgresqlBackup.service` and verifies that the fresh dump exists before the backup starts; Restic includes the dump directory (`/var/backup/postgresql` by default). The scheduled 17:05 `postgresqlBackup` timer is kept as a fallback, but the dump is not assumed to be complete based on timing alone.
- OxiBooru's containerized PostgreSQL data is stored separately at `/var/local/oxibooru/sql`; it remains part of the `/var/local` backup and is restored as a data directory.
- Open WebUI's named volume `open-webui` is stored under `/var/lib/containers/storage/volumes/open-webui/_data`. Because the Podman storage volume directory is not excluded, this named volume is included in the backup.

Configured exclusions apply, so the repository is **not** a full-disk image. It does not contain the boot partition, a complete NixOS installation, the host's generated hardware configuration, or the user's entire home directory. The `docker-backup.sh` prepare/cleanup hooks stop and restart:
- container units in an active or transitioning state (`podman-*.service` and `docker-*.service`, excluding helper units such as `podman-network-*`, `podman-build-*`, `podman-prune`, `podman-auto-update`, `podman-clean-transient`, `podman-restart`, `docker-network-*`, and `docker-build-*`);
- legacy Compose targets `podman-compose-*-root.target` and `docker-compose-*-root.target`;
- the native services listed in `nativeBackupUnits` in `modules/backup.nix` (currently `grafana.service` and `prometheus.service`), which hold state under `/var/lib`.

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
    └── backup/
        └── postgresql/   # only when native PostgreSQL is enabled
```

Inspect the recovered directories and identify which service owns each path before copying anything into the live filesystem:

```bash
sudo find "$RESTORE_DIR/var/lib" "$RESTORE_DIR/var/local" "$RESTORE_DIR/var/backup" \
  -mindepth 1 -maxdepth 3 -print 2>/dev/null | sort
```

Restore only the persistent directories required by the services being recovered. Do not blindly replace all of `/var/lib`; it can contain state belonging to the newly installed operating system and packages.

## 6. Restore persistent data for all services

The backup contains service state found under `/var/lib` and `/var/local`, plus `/var/backup/postgresql` when native PostgreSQL is enabled. Restore each service's persistent data to its original path. The backup does not contain container image layers or the native PostgreSQL data directory under `/var/lib/postgresql` because those paths are excluded; Podman named volumes under `/var/lib/containers/storage/volumes` are included.

### 6.1. Identify each service's persistent directories

List the directories present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var/lib" "$RESTORE_DIR/var/local" "$RESTORE_DIR/var/backup" \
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
systemctl list-units --type=service --state=active 'podman-*.service' 'docker-*.service'
systemctl list-units --type=target --state=active 'podman-compose-*-root.target' 'docker-compose-*-root.target'
```

Stop the Compose targets and standalone container services that are running. For the current configuration, this includes the OxiBooru target and the standalone Open WebUI container:

```bash
sudo systemctl stop podman-compose-oxibooru-root.target podman-open-webui.service
```

If legacy Docker Compose targets or other container units are active, include them as well. Do not stop Podman helper units such as `podman-network-*`, `podman-build-*`, `podman-prune`, `podman-auto-update`, `podman-clean-transient`, or `podman-restart`.

Also stop any native systemd service whose persistent directory you are about to replace. In the current configuration, the native services that write state under `/var/lib` are `grafana.service` and `prometheus.service`. Use the actual unit name found in the NixOS configuration, for example:

```bash
sudo systemctl stop grafana.service prometheus.service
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

### 6.4. Restore native NixOS PostgreSQL dump files (when enabled)

When `services.postgresql.enable` is true, the current `backup.nix` enables `services.postgresqlBackup` and adds the configured dump directory to the Restic paths (`/var/backup/postgresql` by default). Because no database list or custom location is set in the supplied configuration, the NixOS module defaults to a dump of all databases (`all.sql.gz`) using gzip compression. The previous dump may also be present as `all.prev.sql.gz`. The current `backup.nix` prepare hook and dump validation assume this all-databases layout (`postgresqlBackup.service` and `all.sql.gz`); if databases are configured individually later, the module must be updated together with the service names.

Check which dump files are present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var/backup/postgresql" -maxdepth 1 -type f -printf '%f %s bytes\n' 2>/dev/null | sort
```

If the directory exists and contains the expected dump, copy it to the same location on the replacement host:

```bash
sudo mkdir -p /var/backup/postgresql
sudo cp -a "$RESTORE_DIR/var/backup/postgresql/." /var/backup/postgresql/
```

Keep the original file ownership and permissions. The NixOS backup service creates these files as the `postgres` user with restrictive permissions. With the current `backup.nix`, when native PostgreSQL is enabled, the Restic prepare hook starts `postgresqlBackup.service` and fails the backup if `all.sql.gz` is missing, empty, or older than the start of the run (with a 60-second clock-skew allowance). Therefore, if the dump directory is absent from the snapshot, either native PostgreSQL is disabled or the snapshot predates this behavior; do not assume a SQL dump exists.

The SQL dump is imported after the NixOS configuration is activated and the PostgreSQL service is running; see step 7. Do not copy a native PostgreSQL dump into `/var/lib/postgresql`. That directory is intentionally excluded and should be initialized by NixOS/PostgreSQL on the replacement host.

### 6.5. Restore OxiBooru data (containerized PostgreSQL)

OxiBooru uses bind-mounted data under `/var/local`, so its files are included independently of the native PostgreSQL backup mechanism:

- `/var/local/oxibooru/data` — application/media data.
- `/var/local/oxibooru/sql` — the containerized PostgreSQL data directory.

The Podman Compose target is included in the stop procedure in step 6.2. If you are restoring OxiBooru alone, make sure this target is stopped before copying:

```bash
sudo systemctl stop podman-compose-oxibooru-root.target
```

Restore its data from the staging tree:

```bash
sudo mkdir -p /var/local/oxibooru/data /var/local/oxibooru/sql
sudo cp -a "$RESTORE_DIR/var/local/oxibooru/data/." /var/local/oxibooru/data/
sudo cp -a "$RESTORE_DIR/var/local/oxibooru/sql/." /var/local/oxibooru/sql/
```

For the currently tested `postgres:16-alpine` image, the PostgreSQL account used UID/GID `70`. Confirm the account inside the exact image configured for OxiBooru before applying ownership changes, especially if the PostgreSQL image or major version has changed:

```bash
sudo podman run --rm --entrypoint id postgres:16-alpine postgres
```

If the output confirms UID/GID `70`, the previously tested ownership and permission repair is:

```bash
sudo chown -R 70:70 /var/local/oxibooru/sql
sudo chmod 700 /var/local/oxibooru/sql
```

Do not apply that numeric ownership blindly after changing the database image. Use the UID/GID reported by the configured image instead. Apply the same principle to any other database or containerized service: confirm the expected account from its configured image before changing ownership.

### 6.6. Restore Podman named volumes (Open WebUI)

Open WebUI stores its database, users, conversations, files, and session key in the named volume `open-webui`, mounted at `/app/backend/data`. The volume data is included in the backup under `/var/lib/containers/storage/volumes/open-webui/_data`.

Stop the container before restoring the volume:

```bash
sudo systemctl stop podman-open-webui.service
```

Ensure the volume exists. If it does not exist yet, create it with Podman:

```bash
sudo podman volume inspect open-webui >/dev/null 2>&1 || sudo podman volume create open-webui
```

Copy the restored volume contents into the volume data directory, preserving metadata:

```bash
sudo cp -a "$RESTORE_DIR/var/lib/containers/storage/volumes/open-webui/_data/." \
  /var/lib/containers/storage/volumes/open-webui/_data/
```

Confirm the expected ownership for the configured Open WebUI image before changing permissions; do not apply a blanket `chown`. Start the container after the copy:

```bash
sudo systemctl start podman-open-webui.service
```

Once all selected file-based service directories, named volumes, and dump files have been restored, proceed to activate the NixOS configuration.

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

### 7.1. Import the native PostgreSQL dump, if applicable

This step applies only when the host uses the native NixOS PostgreSQL service and the restored snapshot contains `/var/backup/postgresql/all.sql.gz`. Keep applications that depend on this PostgreSQL instance stopped until the import has completed.

Confirm that the configured PostgreSQL major version is compatible with the source host's version, then start the database service:

```bash
sudo systemctl start postgresql.service
sudo systemctl status postgresql.service
```

Restore the all-databases dump into a newly initialized PostgreSQL cluster:

```bash
sudo -u postgres bash -o pipefail -c \
  'gzip -dc /var/backup/postgresql/all.sql.gz | psql -X postgres'
```

Use the actual dump filename if it differs. Run this against a fresh/empty cluster, not on top of an existing database set that you need to preserve. The command above is for the default gzip-compressed `pg_dumpall` output; adapt it only after checking the configured compression and dump format. Do not use this step for OxiBooru's containerized database, which is restored from `/var/local/oxibooru/sql` in step 6.5.

### 7.2. Start the recovered application services

NixOS may start enabled units during activation. Before starting anything manually, check what is already active and what failed:

```bash
sudo systemctl --failed
systemctl list-unit-files --type=target 'podman-compose-*-root.target' 'docker-compose-*-root.target'
sudo podman ps -a
```

Start only the Podman Compose targets (or legacy Docker Compose targets) that should be running on this host. Use the actual target names shown by the command above, for example:

```bash
sudo systemctl start podman-compose-oxibooru-root.target
```

Start native application services after their data and any required databases have been restored:

```bash
sudo systemctl start <service>.service
sudo systemctl status <service>.service
sudo journalctl -u <service>.service -b --no-pager -n 100
```

For OxiBooru, check PostgreSQL readiness and application logs when that service is part of the recovery:

```bash
sudo podman exec oxibooru-sql pg_isready -U oxi -d oxi
sudo podman logs --tail 100 oxibooru-sql
sudo podman logs --tail 100 oxibooru-server
sudo podman logs --tail 100 oxibooru-client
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

When `services.postgresql.enable` is true, `services.postgresqlBackup` is enabled and scheduled for **17:05** as a fallback. The Restic prepare hook also starts `postgresqlBackup.service` explicitly and verifies that the resulting dump is non-empty and recent before Restic begins, so the 15-minute timer gap is no longer relied on. With the current defaults (no explicit database list or location), the dump is written to `/var/backup/postgresql/all.sql.gz` and Restic includes the configured dump directory only when native PostgreSQL is enabled. This hook assumes the all-databases dump (`postgresqlBackup.service` and `all.sql.gz`); changing to per-database dumps requires updating `backup.nix`.

To run the native PostgreSQL dump manually (when the default `all` backup unit is in use), then trigger Restic:

```bash
sudo systemctl start postgresqlBackup.service
sudo systemctl status postgresqlBackup.service
sudo journalctl -u postgresqlBackup.service --no-pager -n 100

sudo systemctl start restic-backups-homelab.service
sudo systemctl status restic-backups-homelab.service
```

If the native PostgreSQL service is disabled, skip the `postgresqlBackup.service` commands. If the PostgreSQL backup configuration is later changed to name individual databases, the prepare hook must be updated to start and validate those `postgresqlBackup-<database>.service` units and files instead.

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

When native PostgreSQL is enabled, also confirm that the dump exists and is non-empty:

```bash
sudo ls -lh /var/backup/postgresql/
```

## Last recorded validation

On 2026-12-29, in the earlier Docker Compose-era configuration and before the Podman migration and `backup.nix` changes documented above:

- Snapshot `e00306f4` was saved successfully; the backup processed approximately 7.3 GiB.
- The Restic repository check completed with `no errors were found` and reported 3 snapshots.
- The active Docker Compose targets were started again after the backup (in that earlier configuration); the OxiBooru client, server, and PostgreSQL containers were running.
- A file-restore test successfully started the restored OxiBooru PostgreSQL 16 data directory and confirmed 31 tables.

The validation above applies to that earlier Docker Compose-era configuration. The Podman migration, the PostgreSQL dump ordering/check, the container-aware and native-service hooks, the refined exclusions, and Podman named-volume inclusion must be verified with a fresh backup and restore check. In particular, confirm that the OxiBooru Podman target and containers are stopped and restarted correctly, that `/var/backup/postgresql/all.sql.gz` appears in the new Restic snapshot when native PostgreSQL is enabled, and that named volumes such as `/var/lib/containers/storage/volumes/open-webui` are present and can be restored.

Update this section after future recovery drills. A successful repository check does not replace a periodic restore test.
