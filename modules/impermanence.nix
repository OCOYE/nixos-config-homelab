{ ... }:

{
  environment.persistence."/persistent" = {
    hideMounts = true;

    directories = [
      "/data"
      "/home"
      "/var/lib"
      "/var/local"
      "/var/backup"
      "/etc/rclone"
      "/etc/opencloud"
      "/etc/NetworkManager/system-connections"
      "/var/cache/restic-backups-homelab"
    ];

    files = [
      "/etc/ssh/ssh_host_ed25519_key"
      "/etc/ssh/ssh_host_ed25519_key.pub"
      "/etc/ssh/ssh_host_rsa_key"
      "/etc/ssh/ssh_host_rsa_key.pub"
      "/etc/ssh/ssh_host_ecdsa_nistp384_key"
      "/etc/ssh/ssh_host_ecdsa_nistp384_key.pub"
      "/etc/ssh/ssh_host_mldsa44_ed25519_key"
      "/etc/ssh/ssh_host_mldsa44_ed25519_key.pub"
      "/etc/machine-id"
    ];
  };
}
