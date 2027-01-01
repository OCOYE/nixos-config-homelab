# Declarative NixOS Infrastructure

This repository describes a Git-managed infrastructure built on NixOS. It brings operating-system settings, network policy, reverse proxying, container configuration, TLS, monitoring, secret management, and persistent-state management under version control. The host is impermanent: the root filesystem is a tmpfs, and only explicitly declared paths under `/persistent` survive reboots.

## Why NixOS?

I chose NixOS because traditional Linux distributions such as Debian, Ubuntu, and RHEL often accumulate manual changes over time. Those changes can become difficult to track, audit, reproduce, and transfer to a new machine—especially when the system has been maintained for a long period.

NixOS takes a different approach: the operating system and its services are defined as code. With Nix flakes and `sops-nix`, this infrastructure is designed to be declarative and reproducible. Packages, firewall rules, reverse-proxy configuration, containers, TLS-related settings, and monitoring are managed through version-controlled configuration rather than undocumented, one-off system changes.

This approach provides several operational benefits:

- **Version-controlled infrastructure:** configuration changes are tracked in Git and can be reviewed over time.
- **Reproducible deployments:** a machine can be rebuilt from the declared configuration instead of relying on a history of manual setup steps.
- **Atomic system generations:** NixOS creates distinct system generations, making it possible to roll back to a previous working configuration when an update causes problems.
- **Centralized secret handling:** `sops-nix` decrypts encrypted secrets at deployment or activation time, keeping plaintext credentials out of the repository.
- **Consistent service management:** system packages and service configuration are maintained through the same declarative workflow.

The goal is to make infrastructure changes explicit, reviewable, and repeatable—from initial deployment to day-to-day maintenance.

## Architecture

The following diagram shows the main request path, application services, monitoring pipeline, and secret-management flow.

```mermaid
graph TD
    Client[Client / Browser] -->|HTTPS / TLS| CF[Cloudflare DNS]
    CF -->|Ports 80/443| Caddy[Caddy Reverse Proxy]

    subgraph NixOS Host
        Caddy -->|Proxy| Grafana[Grafana :3000]
        Caddy -->|Proxy| Workloads[Self-Hosted Workloads]

        NodeExp[Node Exporter :9100] -->|Metrics| Prom[Prometheus :9090]
        Prom -->|Data Source| Grafana

        Sops[sops-nix + Age Key] -.->|Decrypts Secrets| Caddy
        Sops -.->|Decrypts Secrets| Grafana
        Sops -.->|User Password Hash| System[NixOS Users]
    end
```

### Request flow

1. Clients access the services through their public hostnames, with Cloudflare providing DNS.
2. Traffic reaches the NixOS host over ports `80` and `443` and is handled by Caddy.
3. Caddy reverse-proxies requests to the appropriate internal service.

### Monitoring flow

- Node Exporter exposes host-level metrics on port `9100`.
- Prometheus collects those metrics on port `9090`.
- Grafana uses Prometheus as a data source for dashboards and observability.

### Secret management

Secrets are stored encrypted and managed with `sops-nix`, using an Age key for decryption. The configuration makes decrypted secrets available where required, including Caddy, Grafana, and the NixOS user password hash. Plaintext secrets should not be committed to Git.

## Impermanence and persistent state

The host is configured as an impermanent system. The root filesystem (`/`) is a tmpfs, so changes outside explicitly persisted locations are discarded on reboot. `modules/impermanence.nix` binds the following paths from `/persistent`:

- Directories: `/data`, `/home`, `/var/lib`, `/var/local`, `/var/backup`, `/etc/rclone`, `/etc/opencloud`, `/etc/NetworkManager/system-connections`, and `/var/cache/restic-backups-homelab`.
- Files: the SSH host keys under `/etc/ssh/` and `/etc/machine-id`.

Persisting `/etc/machine-id` keeps the host identity stable across reboots; the Impermanence module includes the workaround required for `/etc/machine-id` to be initialized and mounted correctly. `hideMounts = true` adds `x-gvfs-hide` so GVfs-aware file managers do not show the bind mounts; it does not hide them from services or backups.

Consequences for operations:

- Application state must live in one of the persisted directories or in a Podman named volume under `/var/lib/containers/storage/volumes`.
- `/data` stores media and torrents for the *arr stack. It is persisted locally but **intentionally excluded from the Restic backup** because of its size.
- `/var/backup` stores the PostgreSQL logical dump (`/var/backup/postgresql/all.sql.gz`); it is persisted and included in the Restic backup.
- The filesystem layout in `hardware-configuration.nix` is part of the Impermanence design: `/` is tmpfs, `/persistent` is mounted with `neededForBoot = true`, and `/nix` is bind-mounted from `/persistent/nix`. This layout must be preserved when moving to new hardware.

## Core components

| Component | Role | Service port |
| --- | --- | ---: |
| NixOS | Declarative operating system and system configuration | — |
| Nix flakes | Reproducible configuration inputs and deployment definitions | — |
| Impermanence | Declarative persistent-state management on top of a tmpfs root | — |
| `sops-nix` | Encrypted secret management | — |
| Age | Encryption identity used for secret decryption | — |
| Restic + Rclone | Encrypted backups to Google Drive | — |
| Cloudflare DNS | Public DNS for service hostnames | — |
| Caddy | HTTP reverse proxy and TLS endpoint | `80`, `443` |
| Grafana | Metrics visualization and dashboards | `3000` |
| Prometheus | Metrics collection and storage | `9090` |
| Node Exporter | Host metrics exporter | `9100` |

## Persistence and backup modules

The persistence and backup behavior lives in `modules/`:

- `modules/impermanence.nix` declares the `/persistent` storage layout and the directories and files that survive reboots.
- `modules/backup.nix` configures daily Restic backups to Google Drive through Rclone. It defines the backup paths and exclusions, the retention policy, the PostgreSQL dump check, the SOPS-managed Restic/Rclone credentials, and `nativeBackupUnits`, the native services that must be stopped for an application-consistent snapshot.
- `modules/scripts/docker-backup.sh` is the prepare/cleanup hook used by Restic. It discovers active `podman-*.service`/`docker-*.service` units and legacy Compose targets, stops them together with the native services from `nativeBackupUnits`, and restarts and verifies them after the backup.

Podman image layers and caches are excluded from the backup, while Podman named volumes under `/var/lib/containers/storage/volumes` are included. Native PostgreSQL data under `/var/lib/postgresql` is excluded and replaced by a fresh logical dump taken before the Restic snapshot.

## Configuration principles

- **Declarative by default:** system and service state should be expressed in Nix configuration.
- **Git as the source of truth:** infrastructure changes should be committed and reviewable.
- **Secrets stay encrypted:** credentials and other sensitive values should be handled through `sops-nix`, not stored as plaintext in the repository.
- **Explicit persistence:** state that must survive reboots must be declared in `modules/impermanence.nix`; everything else on the tmpfs root is ephemeral.
- **Recoverability:** system generations provide a rollback path when a configuration change introduces a regression, while Restic protects the declared persistent service data.
- **Reproducibility:** rebuilds should rely on declared configuration and pinned inputs, not undocumented manual steps.

## Operational model

The intended lifecycle is configuration-driven: update the NixOS configuration, review and commit the change, then apply it to the host. Because the exact deployment commands and repository layout depend on the configuration in this repository, they are intentionally not prescribed here.

For recovery, NixOS system generations make it possible to select a previous system configuration if a deployment does not behave as expected. Encrypted secrets must also remain available to the host through the configured Age identity for services that depend on them.

## Scope

This README documents the infrastructure architecture and its design principles. It does not publish secret values, private hostnames, credentials, or machine-specific deployment details.

## Deployment
```bash
sudo nixos-rebuild switch --flake .
```

## Observability Preview

![Grafana Node Exporter Dashboard](./assets/grafana-dashboard.jpg)

## Disaster Recovery

See [DISASTER-RECOVERY.md](DISASTER-RECOVERY.md) for the recovery
procedure, including NixOS reinstallation, secret recovery, Impermanence
layout preservation, and Restic data restoration to the `/persistent` paths.

## License

This project is released into the public domain under the [Unlicense](LICENSE).
