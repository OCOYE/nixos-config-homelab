{ config, lib, pkgs, ... }:

let
  dockerBackup = pkgs.writeShellApplication {
    name = "docker-backup";
    runtimeInputs = [
      pkgs.systemd
      pkgs.gawk
      pkgs.gnugrep
    ];
    text = builtins.readFile ./scripts/docker-backup.sh;
  };
in

{
  environment.systemPackages = with pkgs; [
    restic
    rclone
  ];

  # Ativa automaticamente quando você habilitar algum serviço nativo com Postgres (ex: Immich)
  services.postgresqlBackup = lib.mkIf config.services.postgresql.enable {
    enable = true;
    startAt = "17:05"; # Roda 15 min antes do Restic (17:20)
  };

  services.restic.backups.homelab = {
    repository =
      "rclone:gdrive:Homelab_NixOS_Backups/Restic_Repository";

    passwordFile = config.sops.secrets.restic-password.path;
    rcloneConfigFile = config.sops.secrets.rclone-config.path;
    backupPrepareCommand = "${dockerBackup}/bin/docker-backup prepare";
    backupCleanupCommand = "${dockerBackup}/bin/docker-backup cleanup";

    initialize = true;

    paths = [
      "/var/lib"
      "/var/local"
    ] ++ lib.optionals config.services.postgresql.enable [
      "/var/backup"
    ];

    exclude = [
      "/var/cache"
      "*.tmp"
      "*.log"
      "/var/lib/docker/overlay2"
      "/var/lib/docker/image"
      "/var/lib/docker/buildkit"
      "/var/lib/containers/storage"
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
