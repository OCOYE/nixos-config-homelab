# Declarative NixOS Infrastructure

This repository describes a Git-managed infrastructure built on NixOS. It brings operating-system settings, network policy, reverse proxying, container configuration, TLS, monitoring, and secret management under version control.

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

## Core components

| Component | Role | Service port |
| --- | --- | ---: |
| NixOS | Declarative operating system and system configuration | — |
| Nix flakes | Reproducible configuration inputs and deployment definitions | — |
| `sops-nix` | Encrypted secret management | — |
| Age | Encryption identity used for secret decryption | — |
| Cloudflare DNS | Public DNS for service hostnames | — |
| Caddy | HTTP reverse proxy and TLS endpoint | `80`, `443` |
| Grafana | Metrics visualization and dashboards | `3000` |
| Prometheus | Metrics collection and storage | `9090` |
| Node Exporter | Host metrics exporter | `9100` |

## Configuration principles

- **Declarative by default:** system and service state should be expressed in Nix configuration.
- **Git as the source of truth:** infrastructure changes should be committed and reviewable.
- **Secrets stay encrypted:** credentials and other sensitive values should be handled through `sops-nix`, not stored as plaintext in the repository.
- **Recoverability:** system generations provide a rollback path when a configuration change introduces a regression.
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
procedure, including NixOS reinstallation, secret recovery, and
Restic data restoration.

## License

This project is released into the public domain under the [Unlicense](LICENSE).
