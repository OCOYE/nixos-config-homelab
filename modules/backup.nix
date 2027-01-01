{ config, lib, pkgs, ... }:

let
  # Native NixOS services whose persistent state lives under the paths Restic
  # backs up (/var/lib, /var/local). They are stopped by the prepare hook and
  # restarted by the cleanup hook so the backup is application-consistent.
  #
  # Add a service here whenever a new native service stores data under those
  # paths. Container units (podman-*.service / docker-*.service) are discovered
  # automatically by modules/scripts/docker-backup.sh.
  # The *arr stack stores its SQLite databases and configuration under
  # /var/lib (prowlarr, radarr, sonarr, bazarr, qBittorrent, jellyfin and
  # seerr), which is already covered by the Restic paths below. Stopping the
  # units keeps those databases application-consistent during the snapshot.
  # FlareSolverr is stateless and therefore needs no quiescing.
  # Caddy and Tailscale keep state under /var/lib/caddy and /var/lib/tailscale.
  # Redis is the Immich cache instance and stores its state under
  # /var/lib/redis-immich. PostgreSQL is intentionally not listed: its raw data
  # directory is excluded and the prepare hook takes a logical dump instead.
  nativeBackupUnits =
    [
      "caddy.service"
      "tailscale.service"
      "grafana.service"
      "prometheus.service"
      "opencloud.service"
      "immich-server.service"
    ]
    ++ lib.optionals (config.services.redis.servers.immich.enable or false) [ "redis-immich.service" ]
    ++ lib.optionals config.services.prowlarr.enable [ "prowlarr.service" ]
    ++ lib.optionals config.services.radarr.enable [ "radarr.service" ]
    ++ lib.optionals config.services.sonarr.enable [ "sonarr.service" ]
    ++ lib.optionals config.services.bazarr.enable [ "bazarr.service" ]
    ++ lib.optionals config.services.qbittorrent.enable [ "qbittorrent.service" ]
    ++ lib.optionals config.services.jellyfin.enable [ "jellyfin.service" ]
    ++ lib.optionals config.services.seerr.enable [ "seerr.service" ];

  dockerBackup = pkgs.writeShellApplication {
    name = "docker-backup";
    runtimeInputs = [
      pkgs.systemd
      pkgs.gawk
      pkgs.gnugrep
    ];
    runtimeEnv = {
      BACKUP_STATE_DIR = "/run/restic-container-backup";
      BACKUP_NATIVE_UNITS = lib.concatStringsSep "\n" nativeBackupUnits;
    };
    text = builtins.readFile ./scripts/docker-backup.sh;
  };

  # PostgreSQL is optional: only when the native service is enabled do we add
  # its logical dump directory to the backup and make Restic wait for the dump.
  postgresqlEnabled = config.services.postgresql.enable;
  postgresqlDumpDir = config.services.postgresqlBackup.location;
  postgresqlDumpFile = "${postgresqlDumpDir}/all.sql.gz";

  # Fail the Restic service if the PostgreSQL dump is missing, empty or older
  # than the start of the current backup run. The dump is refreshed by the
  # postgresqlBackup service executed from the prepare hook.
  postgresqlDumpCheck = ''
    if [[ ! -s ${lib.escapeShellArg postgresqlDumpFile} ]]; then
      echo "PostgreSQL dump ${postgresqlDumpFile} is missing or empty." >&2
      exit 1
    fi
    dump_mtime=$(stat -c %Y ${lib.escapeShellArg postgresqlDumpFile})
    run_start=$(date +%s)
    # Allow a small clock skew between the dump and this check.
    if (( dump_mtime + 60 < run_start )); then
      echo "PostgreSQL dump ${postgresqlDumpFile} is stale." >&2
      exit 1
    fi
  '';
in

{
  environment.systemPackages = with pkgs; [
    restic
    rclone
  ];

  # Enables automatically when a native PostgreSQL service is configured.
  services.postgresqlBackup = lib.mkIf postgresqlEnabled {
    enable = true;
    # Kept as a schedule for manual/fallback runs, but the Restic prepare hook
    # starts this service explicitly to guarantee ordering.
    startAt = "17:05";
  };

  services.restic.backups.homelab = {
    repository =
      "rclone:gdrive:Homelab_NixOS_Backups/Restic_Repository";

    passwordFile = config.sops.secrets.restic-password.path;
    rcloneConfigFile = config.sops.secrets.rclone-config.path;

    backupPrepareCommand = ''
      ${dockerBackup}/bin/docker-backup prepare
      ${lib.optionalString postgresqlEnabled ''
        systemctl start postgresqlBackup.service
        ${postgresqlDumpCheck}
      ''}
    '';
    backupCleanupCommand = "${dockerBackup}/bin/docker-backup cleanup";

    initialize = true;

    paths = [
      "/var/lib"
      "/var/local"
    ] ++ lib.optionals postgresqlEnabled [
      postgresqlDumpDir
    ];

    # Exclude only Podman/Docker image layers and caches, never the storage
    # volume directory: named volumes under
    # /var/lib/containers/storage/volumes hold persistent application data.
    exclude = [
      "/var/cache"
      "*.tmp"
      "*.log"
      "/var/lib/docker/overlay2"
      "/var/lib/docker/image"
      "/var/lib/docker/buildkit"
      "/var/lib/containers/storage/overlay"
      "/var/lib/containers/storage/overlay-images"
      "/var/lib/containers/storage/overlay-layers"
      "/var/lib/containers/storage/tmp"
      "/var/lib/containers/storage/cache"
      "/var/lib/postgresql"
    ];

    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 12"
      "--keep-yearly 2"
    ];

    timerConfig = {
      OnCalendar = "17:20";
      Persistent = true;
    };
  };

  sops.secrets.restic-password = {
    sopsFile = ../secrets/secrets.yaml;
    key = "restic_password";
    owner = "root";
    mode = "0400";
  };

  sops.secrets.rclone-config = {
    sopsFile = ../secrets/rclone.conf.enc;
    format = "binary";
    owner = "root";
    mode = "0400";
  };
}
