
{ config, pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    restic
    rclone
  ];

  services.restic.backups.homelab = {
    repository =
      "rclone:gdrive:Homelab_NixOS_Backups/Restic_Repository";

    passwordFile = config.sops.secrets.restic-password.path;
    rcloneConfigFile = config.sops.secrets.rclone-config.path;

    initialize = true;

    paths = [
      "/etc/nixos"
      "/home"
      "/var/lib"
    ];

    exclude = [
      "/var/cache"
      "/home/*/.cache"
      "*.tmp"
    ];

    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 12"
      "--keep-yearly 2"
    ];

    timerConfig = {
      OnCalendar = "19:00";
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
