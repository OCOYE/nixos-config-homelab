# Disaster Recovery Runbook

This document describes how to recover the NixOS configuration and persistent application data for this homelab after a system-disk failure or migration to replacement hardware.

It is a recovery procedure, not a bootable system image. The NixOS configuration is stored in Git, while Restic stores persistent data in Google Drive through Rclone. SOPS encrypts the Restic password and Rclone configuration; the Age private key is kept separately in Bitwarden.

The host uses Impermanence: `/` is a tmpfs and persistent state lives under `/persistent`. At boot, paths listed in `modules/impermanence.nix` (including `/var/lib`, `/var/local`, `/var/backup`, `/data`, and `/home`) are bind-mounted from `/persistent/...`.

## Recovery scope and limitations

The current Restic job backs up these host paths:

- `/var/lib`
- `/var/local`
- the configured native database dump directory, when a native database backup service is enabled. In the current configuration PostgreSQL is enabled by `services.immich`, so `/var/backup/postgresql` is included and `all.sql.gz` is the active logical dump.

With Impermanence, `/var/lib`, `/var/local`, and `/var/backup` are bind mounts of `/persistent/var/lib`, `/persistent/var/local`, and `/persistent/var/backup`. Restic follows those bind mounts, so the snapshot contains the data from those persistent directories. When restoring on a fresh impermanent system, write to the `/persistent/...` paths as described in step 6.

The current exclusions are:

- `/var/cache`, `*.tmp`, and `*.log`.
- `/var/lib/docker/overlay2`, `/var/lib/docker/image`, and `/var/lib/docker/buildkit`.
- `/var/lib/containers/storage/overlay`, `/var/lib/containers/storage/overlay-images`, `/var/lib/containers/storage/overlay-layers`, `/var/lib/containers/storage/tmp`, and `/var/lib/containers/storage/cache`.
- `/var/lib/postgresql`.

This has several recovery implications:

- Podman/Docker image layers, image metadata, and BuildKit cache are not backed up. Container definitions and image references come from Git; pull or rebuild those images after recovery. User-uploaded application files under `/var/local` are not excluded by these paths.
- **Podman named volumes are backed up**: `/var/lib/containers/storage/volumes` is intentionally not excluded, so persistent data stored in named volumes (for example under `/var/lib/containers/storage/volumes/<name>/_data`) is included in the snapshot.
- Native database data directories excluded from the backup are not restored as raw files. `modules/backup.nix` adds the PostgreSQL dump directory to the Restic paths, enables `services.postgresqlBackup`, and the prepare hook starts `postgresqlBackup.service` and verifies that `/var/backup/postgresql/all.sql.gz` is non-empty and recent before the backup starts.
- Containerized database data stored under `/var/local` or in a named volume remains part of the backup and is restored as ordinary persistent data.
- `/data` (the `*arr` media and torrents directories) is persisted by Impermanence but is **intentionally not backed up** because of its size. `/home`, `/etc/rclone`, `/etc/opencloud`, `/etc/NetworkManager/system-connections`, and `/var/cache/restic-backups-homelab` are also persisted but not included in the Restic backup; the NixOS configuration and secrets are recovered from Git and Bitwarden.
- `/var/backup` is persisted so the PostgreSQL dump directory survives reboots; the configured dump directory is still included in the Restic snapshot.

Configured exclusions apply, so the repository is **not** a full-disk image. It does not contain the boot partition, a complete NixOS installation, the host's generated hardware configuration, `/data`, or the user's entire home directory. The `docker-backup.sh` prepare/cleanup hooks stop and restart:
- container units in an active or transitioning state (`podman-*.service` and `docker-*.service`, excluding helper units such as `podman-network-*`, `podman-build-*`, `podman-prune`, `podman-auto-update`, `podman-clean-transient`, `podman-restart`, `docker-network-*`, and `docker-build-*`);
- legacy Compose targets `podman-compose-*-root.target` and `docker-compose-*-root.target`;
- the native services listed in `nativeBackupUnits` in `modules/backup.nix`: currently `caddy.service`, `tailscale.service`, `grafana.service`, `prometheus.service`, `opencloud.service`, `immich-server.service`, `redis-immich.service` (when the Immich Redis cache is enabled), and the enabled *arr stack services (`prowlarr`, `radarr`, `sonarr`, `bazarr`, `qbittorrent`, `jellyfin`, and `seerr`). PostgreSQL is not stopped because its raw data directory is excluded and the logical dump is taken while it runs.

The NixOS configuration is recovered from Git. A new machine must generate its own `hardware-configuration.nix`; do not reuse the old machine's hardware identifiers on different hardware. However, the current `hardware-configuration.nix` also contains the Impermanence filesystem layout (`/` tmpfs, `/persistent` with `neededForBoot = true`, and `/nix` bind-mounted from `/persistent/nix`). Preserve and adapt that layout when preparing the replacement machine; see step 2. The Age private key must be recovered separately from Bitwarden.

## Recovery prerequisites

Before starting, make sure you have:

- A replacement x86_64 machine with a working network connection and enough disk space for the NixOS installation and restored data.
- Access to the Git repository: `git@github.com:OCOYE/nixos-config-homelab.git`.
- Access to Bitwarden and the Age identity used by SOPS.
- Access to the Google Drive account used by the Rclone configuration.
- The disk layout and boot mode (UEFI/BIOS) appropriate for the replacement machine.

Do not publish or paste the Age private key, Restic password, or decrypted Rclone configuration into Git, tickets, chat, or logs.

## 1. Install NixOS on the replacement machine

1. Install NixOS for the target machine using the official NixOS installation instructions and a disk layout appropriate for that hardware. Because of Impermanence, the target layout must provide `/` as tmpfs, a persistent filesystem mounted at `/persistent` (ext4 in the current configuration) with `neededForBoot = true`, `/nix` bind-mounted from `/persistent/nix` with `neededForBoot = true`, and `/boot` appropriate for the machine. Do not rely on the installer's default single-root layout if you want to preserve Impermanence.
2. Create the `homelab` user. The current configuration expects the Age key at `/persistent/etc/sops/age/keys.txt`, directly on the persistent filesystem so it is available during early boot before systemd mounts `/home`.
3. Complete the initial installation and boot into the installed NixOS system.

The repository currently targets `x86_64-linux`. Keep the existing `system.stateVersion` value (`26.05`) unchanged during recovery; it describes the original installation's compatibility baseline and should not be changed just because the machine is new.

## 2. Restore the configuration from Git

As the `homelab` user:

```bash
git clone git@github.com:OCOYE/nixos-config-homelab.git ~/nixos-config
cd ~/nixos-config
```

Generate the hardware configuration on the replacement machine during installation. Do **not** blindly copy the generated file over the repository's `hardware-configuration.nix`: the repository file also contains the Impermanence filesystem layout. Merge the generated hardware-specific entries with the existing Impermanence entries, updating device UUIDs for the replacement disk.

At minimum, keep or recreate these entries (replace `<NEW-PERSISTENT-UUID>` with the UUID of the new persistent filesystem, for example from `blkid` or the generated file):

```nix
fileSystems."/" = {
  device = "none";
  fsType = "tmpfs";
  options = [ "defaults" "size=2500M" "mode=755" ];
};

fileSystems."/persistent" = {
  device = "/dev/disk/by-uuid/<NEW-PERSISTENT-UUID>";
  fsType = "ext4";
  neededForBoot = true;
};

fileSystems."/nix" = {
  device = "/persistent/nix";
  fsType = "none";
  options = [ "bind" ];
  neededForBoot = true;
};
```

Keep the `/boot` entry, kernel modules, and other hardware-specific settings generated for the replacement machine. Review the merged file before continuing:

```bash
sed -n '1,240p' ./hardware-configuration.nix
```

Do not copy the old machine's device identifiers, filesystems, kernel modules, or boot settings to different hardware.

## 3. Restore the Age identity

Retrieve the Age private key from Bitwarden and place it at the path expected by the NixOS configuration. `/persistent` is mounted early (`neededForBoot = true`), so this path is available during stage-2 activation before systemd mounts `/home`:

```bash
sudo install -d -m 0700 /persistent/etc/sops/age
# Place the recovered Age private key at:
# /persistent/etc/sops/age/keys.txt
sudo install -m 0400 -o root -g root /path/to/recovered-keys.txt /persistent/etc/sops/age/keys.txt
```

If you also want to run `sops` interactively as `homelab`, keep a separate copy in `~/.config/sops/age/keys.txt` with mode `0600`, or point `SOPS_AGE_KEY_FILE` at the persistent path when using `sudo`.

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

Restore to a temporary location first. Do not restore `/var/lib` or `/var/local` directly over a running system. Restore into a directory on `/persistent`, not `$HOME`: `/home` is bind-mounted from `/persistent/home` after Impermanence activation and `/` is tmpfs, so a staging directory under `$HOME` may be shadowed or lost on reboot. A directory under `/persistent` survives reboots and is not shadowed by the Impermanence mounts.

```bash
export RESTORE_DIR="/persistent/restic-restore-$(date +%F)"
sudo mkdir -p "$RESTORE_DIR"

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

Inspect the recovered directories and identify which service owns each path before copying anything into the persistent filesystem:

```bash
sudo find "$RESTORE_DIR/var" \
  -mindepth 1 -maxdepth 4 -print 2>/dev/null | sort
```

Restore only the persistent directories required by the services being recovered. Do not blindly replace all of `/persistent/var/lib`; it can contain state belonging to the newly installed operating system and packages.

## 6. Restore persistent data for all services

The backup contains service state found under `/var/lib` and `/var/local`, plus the configured native database dump directory. Restore each service's persistent data to its original path under `/persistent` (`/persistent/var/lib`, `/persistent/var/local`, and `/persistent/var/backup`). Do not copy into `/var/lib`, `/var/local`, or `/var/backup` before activation: on the replacement machine those paths are tmpfs locations until Impermanence bind-mounts them from `/persistent` at boot, so data copied there would be lost or shadowed. The backup does not contain container image layers or excluded raw database data directories; Podman named volumes under `/var/lib/containers/storage/volumes` are included. `/data` is intentionally not part of the backup.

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

The current configuration's main persistent locations are:

| Service / component | Persistent location |
| --- | --- |
| Caddy | `/var/lib/caddy` |
| Tailscale | `/var/lib/tailscale` |
| Grafana | `/var/lib/grafana` |
| Prometheus | `/var/lib/prometheus` |
| OpenCloud | `/var/lib/opencloud` |
| Immich | `/var/lib/immich`, `/var/backup/postgresql/all.sql.gz`, `/var/lib/redis-immich` |
| Open WebUI (Podman named volume) | `/var/lib/containers/storage/volumes/open-webui/_data` |
| Monbooru | `/var/lib/monbooru` |
| Monloader | `/var/lib/monloader` |
| *arr stack | `/var/lib/prowlarr`, `/var/lib/radarr`, `/var/lib/sonarr`, `/var/lib/bazarr`, `/var/lib/qBittorrent`, `/var/lib/jellyfin`, `/var/lib/seerr` |
| SearXNG | No persistent application data (settings regenerated from SOPS) |
| Media and torrents | `/data` — intentionally not backed up |

These are the current paths; re-check with the grep command after configuration changes. Remember that before activation they must be restored under `/persistent/...` as described below.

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

Restore only the directories identified in step 6.1. Copy the contents from the staging tree into the matching path under `/persistent`, preserving file metadata:

```bash
# Example for a service whose persistent state is /var/lib/<service>:
sudo mkdir -p /persistent/var/lib/<service>
sudo cp -a "$RESTORE_DIR/var/lib/<service>/." /persistent/var/lib/<service>/

# Example for an application whose data is stored in /var/local/<service>:
sudo mkdir -p /persistent/var/local/<service>
sudo cp -a "$RESTORE_DIR/var/local/<service>/." /persistent/var/local/<service>/
```

After activation, the Impermanence bind mounts expose these directories at `/var/lib/<service>` and `/var/local/<service>`. Replace `<service>` with the real directory name. Repeat the appropriate copy for every persistent service directory you intend to recover. Do not copy the entire `/var/lib` or `/var/local` tree over the new installation: those roots may contain state created by the replacement NixOS system, and blindly merging everything can overwrite or mix incompatible system state.

After copying, inspect ownership and permissions:

```bash
sudo stat -c '%U:%G (%u:%g) mode=%a %n' /persistent/var/lib/<service> /persistent/var/local/<service> 2>/dev/null
```

Compare the recovered numeric UID/GID with the service account configured on the replacement host (`id <user>`) or, for containers, with the account inside the exact image being deployed. `cp -a` preserves the old ownership; it does not guarantee that those IDs are correct on different hardware or after a configuration/image change. Correct ownership only when you have confirmed the expected user and group. Do not apply a blanket `chown` to all restored paths.

### 6.4. Restore Podman named volumes

Named volumes are stored under `/var/lib/containers/storage/volumes/<volume>/_data` (persisted at `/persistent/var/lib/containers/storage/volumes/<volume>/_data`) and are included in the backup. List the volumes present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var/lib/containers/storage/volumes" \
  -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort
```

For each volume that belongs to a service being recovered, copy its restored contents into the persistent storage path. Before activation, use `/persistent/var/lib/containers/storage/volumes/...`; after activation the Impermanence bind mount exposes the same data at `/var/lib/containers/storage/volumes/...`:

```bash
sudo mkdir -p "/persistent/var/lib/containers/storage/volumes/<volume>/_data"
sudo cp -a "$RESTORE_DIR/var/lib/containers/storage/volumes/<volume>/_data/." \
  "/persistent/var/lib/containers/storage/volumes/<volume>/_data/"
```

If the host is already booted with Impermanence active, you can create the volume with `sudo podman volume create <volume>` first; either way, the data must end up under `/persistent/var/lib/containers/storage/volumes/<volume>/_data`. Replace `<volume>` with the real volume name. Confirm the expected ownership for the configured container image before changing permissions; do not apply a blanket `chown`. Stop the containers that use the volume before restoring it, as described in step 6.2.

### 6.5. Restore native database dump files (when configured)

PostgreSQL is currently enabled by `services.immich`. `modules/backup.nix` adds its configured dump directory (`/var/backup/postgresql`) to the Restic paths and the prepare hook ensures a fresh logical dump (`all.sql.gz`) exists before the backup starts. The restored snapshot therefore contains dump files under `var/backup/postgresql/`.

Check which dump files are present in the restored snapshot:

```bash
sudo find "$RESTORE_DIR/var/backup" -type f -printf '%p %s bytes\n' 2>/dev/null | sort
```

Copy the dump into the persistent dump directory (replace the path if `services.postgresqlBackup.location` is changed in `modules/backup.nix`):

```bash
sudo mkdir -p /persistent/var/backup/postgresql
sudo cp -a "$RESTORE_DIR/var/backup/postgresql/." /persistent/var/backup/postgresql/
```

After activation, `/var/backup/postgresql` is available through the Impermanence bind mount. The dump is imported after the NixOS configuration is activated and the database service is running; see step 7. Do not copy a logical dump into the database's raw data directory (`/var/lib/postgresql`). That directory is intentionally excluded and should be initialized by NixOS on the replacement host.

## 7. Activate the NixOS configuration and start services

Once the correct hardware configuration and file-based service data are in place, activate the flake:

```bash
sudo nixos-rebuild switch --flake .#homelab
```

The Age identity must be in place before activation so `sops-nix` can decrypt the configured secrets. After activation, confirm that the Impermanence bind mounts are active and point to `/persistent`:

```bash
findmnt /var/lib
findmnt /var/local
findmnt /var/backup
```

These should show `/persistent/var/lib`, `/persistent/var/local`, and `/persistent/var/backup` as sources. If they do not, reboot before continuing so the Impermanence mount units run at boot. Then confirm the runtime secrets exist:

```bash
sudo test -s /run/secrets/restic-password
sudo test -s /run/secrets/rclone-config
```

Check for failed systemd units:

```bash
sudo systemctl --failed
```

### 7.1. Import native database dumps, if applicable

This step applies in the current configuration because `services.immich` enables PostgreSQL and the restored snapshot contains `/var/backup/postgresql/all.sql.gz`. Keep applications that depend on the database (such as `immich-server.service`) stopped until the import has completed.

Confirm that the database version on the replacement host is compatible with the version that produced the dump, then start the database service and import the dump using the database engine's documented restore procedure. For the NixOS `services.postgresqlBackup` dump, stop dependent applications and restore `all.sql.gz` as the `postgres` user, for example:

```bash
sudo systemctl start postgresql.service
sudo systemctl stop immich-server.service
gunzip -c /var/backup/postgresql/all.sql.gz | sudo -u postgres psql
```

Run the import against a fresh/empty database instance, not on top of existing data that you need to preserve. Because NixOS may already have created the Immich role or database, review any errors about existing roles/databases or adjust the restore procedure accordingly.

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
# After the restore has been validated, remove the staging tree:
sudo rm -rf "$RESTORE_DIR"
unset DR_SECRETS_DIR RESTIC_REPOSITORY RESTORE_DIR
```

Keep the Age private key in its protected location. Do not delete the only available copy in Bitwarden.

## Routine backup and verification

The configured Restic systemd service runs daily at **17:20** and applies the configured retention policy:

- 7 daily snapshots
- 4 weekly snapshots
- 12 monthly snapshots
- 2 yearly snapshots

PostgreSQL is currently enabled by `services.immich`. `modules/backup.nix` enables `services.postgresqlBackup` and schedules it at **17:05** as a fallback. The Restic prepare hook starts the database backup service explicitly and verifies that `/var/backup/postgresql/all.sql.gz` is non-empty and recent before Restic begins. The hook assumes the default dump layout; changing the database backup configuration requires updating `backup.nix`. `/var/backup` is persisted by Impermanence, so the dump directory survives reboots.

To trigger the Restic backup manually:

```bash
sudo systemctl start restic-backups-homelab.service
sudo systemctl status restic-backups-homelab.service
```

If PostgreSQL is enabled (currently via Immich), trigger the database backup first and verify it completed successfully, or rely on the prepare hook which does this automatically before Restic starts.

The `docker-backup.sh` prepare hook stops container units in an active or transitioning state (`podman-*.service` and `docker-*.service`, excluding helper units), active legacy Compose targets, and the native services listed in `nativeBackupUnits` in `modules/backup.nix` (currently including `caddy`, `tailscale`, `redis-immich`, monitoring, OpenCloud, Immich, and the enabled *arr stack); the cleanup hook restarts the recorded units and verifies they are active again, keeping the state file for retry if recovery is incomplete. Native services that store state under `/var/lib` or `/var/local` must be added to `nativeBackupUnits`; otherwise their files may be copied while the service is running. `/data` is intentionally not backed up.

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

When PostgreSQL is enabled (currently via Immich), also confirm that `/var/backup/postgresql/all.sql.gz` exists and is non-empty. Confirm that the new snapshot includes the PostgreSQL dump path and the Podman named volumes under `/var/lib/containers/storage/volumes`, while `/data` remains excluded as intended.

## Last recorded validation

On 2026-12-29, in the earlier Docker Compose-era configuration and before the Podman migration, the Impermanence layout, and the `backup.nix` changes documented above:

- Snapshot `e00306f4` was saved successfully; the backup processed approximately 7.3 GiB.
- The Restic repository check completed with `no errors were found` and reported 3 snapshots.
- The active Docker Compose targets were started again after the backup (in that earlier configuration), and the restored containers were running.
- A file-restore test successfully started a restored database data directory and confirmed that its tables were present.

The validation above applies to that earlier Docker Compose-era configuration. The Podman migration, the Impermanence filesystem layout and `/persistent` restore targets, the database dump ordering/check, the container-aware and native-service hooks (including `caddy`, `tailscale`, and `redis-immich`), the refined exclusions, the persisted `/var/backup` dump directory, and Podman named-volume inclusion must be verified with a fresh backup and restore check. In particular, confirm that container targets and containers are stopped and restarted correctly, that configured database dumps appear in the new Restic snapshot, that `/var/backup/postgresql/all.sql.gz` is restorable after reboot, that named volumes under `/var/lib/containers/storage/volumes` are present and can be restored, and that `/data` remains excluded as intended.

Update this section after future recovery drills. A successful repository check does not replace a periodic restore test.
