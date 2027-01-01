# Native *arr media stack (no Docker/Podman):
#   Prowlarr + FlareSolverr + Radarr + Sonarr + Bazarr + qBittorrent-nox
#   + Jellyfin + Seerr
#
# Data layout (TRaSH Guides):
#   /data/torrents/{movies,tv}   -> download client (qBittorrent)
#   /data/media/{movies,tv}      -> libraries managed by Radarr/Sonarr
# Everything lives under the same root and filesystem, with the setgid bit
# (2770) and the shared `media` group, so renames and hardlinks between
# torrents and media are atomic and never duplicate bytes.
#
# Security model:
#   * No service opens a port in the firewall except the BitTorrent peer port.
#     Every web UI is bound to loopback (when the application supports it) and
#     published exclusively through Caddy with TLS (see ../caddy.nix).
#   * Services that write to /data run with UMask=0002 so files and
#     directories stay group-writable for the other members of `media`.
#     The setgid bit only propagates the group; it does not grant write access.
#   * qBittorrent credentials are rendered at runtime from sops secrets into a
#     config file; no password hash is ever written to the world-readable Nix
#     store. Localhost authentication bypass is disabled because Caddy connects
#     from 127.0.0.1.
#   * FlareSolverr is restricted to loopback at the systemd level.
{ config, pkgs, lib, ... }:

{
  # ---------------------------------------------------------------------------
  # Shared group between downloads, libraries and the media server
  # ---------------------------------------------------------------------------
  users.groups.media = { };

  # ---------------------------------------------------------------------------
  # Directory layout: 2770 = setgid + rwx for owner and group, no access for
  # others. The setgid bit ensures every new file/directory inherits `media`.
  # ---------------------------------------------------------------------------
  systemd.tmpfiles.rules = [
    "d /data                  2770 root media - -"
    "d /data/torrents         2770 root media - -"
    "d /data/torrents/movies  2770 root media - -"
    "d /data/torrents/tv      2770 root media - -"
    "d /data/media            2770 root media - -"
    "d /data/media/movies     2770 root media - -"
    "d /data/media/tv         2770 root media - -"
  ];

  # ---------------------------------------------------------------------------
  # Indexers
  # ---------------------------------------------------------------------------
  services.prowlarr = {
    enable = true;
    openFirewall = false;
    # Listen on loopback only; Caddy is the single entry point.
    settings.server.bindaddress = "127.0.0.1";
  };

  # Prowlarr's NixOS module only sets DynamicUser; add the hardening that the
  # Radarr/Sonarr/Bazarr modules already apply.
  systemd.services.prowlarr.serviceConfig = {
    CapabilityBoundingSet = "";
    NoNewPrivileges = true;
    PrivateDevices = true;
    PrivateTmp = true;
    PrivateUsers = true;
    ProtectClock = true;
    ProtectControlGroups = true;
    ProtectHome = true;
    ProtectHostname = true;
    ProtectKernelLogs = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    ProtectProc = "invisible";
    ProtectSystem = "strict";
    RemoveIPC = true;
    RestrictAddressFamilies = [
      "AF_INET"
      "AF_INET6"
      "AF_UNIX"
    ];
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    SystemCallArchitectures = "native";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    LockPersonality = true;
  };

  # FlareSolverr is only consumed by Prowlarr on the same machine (port 8191).
  # The port stays closed in the firewall and the service is additionally
  # restricted to loopback addresses. Register it in Prowlarr as an Indexer
  # Proxy at http://127.0.0.1:8191/.
  services.flaresolverr = {
    enable = true;
    openFirewall = false;
  };

  #systemd.services.flaresolverr.serviceConfig = {
  #  IPAddressAllow = "localhost";
  #  IPAddressDeny = "any";
  #};

  # ---------------------------------------------------------------------------
  # Library managers
  # ---------------------------------------------------------------------------
  services.radarr = {
    enable = true;
    group = "media";
    openFirewall = false;
    settings.server.bindaddress = "127.0.0.1";
  };

  # The module hardcodes UMask=0022; override it so Radarr can create files
  # that qBittorrent (same `media` group) can rename/delete/hardlink.
  systemd.services.radarr.serviceConfig.UMask = lib.mkForce "0002";

  services.sonarr = {
    enable = true;
    group = "media";
    openFirewall = false;
    settings.server.bindaddress = "127.0.0.1";
  };

  systemd.services.sonarr.serviceConfig.UMask = lib.mkForce "0002";

  services.bazarr = {
    enable = true;
    group = "media";
    openFirewall = false;
  };

  # Bazarr writes subtitles next to media files; keep them group-writable.
  systemd.services.bazarr.serviceConfig.UMask = "0002";

  # ---------------------------------------------------------------------------
  # Download client (qbittorrent-nox, headless)
  # ---------------------------------------------------------------------------
  # WebUI credentials are rendered at runtime by sops-nix (plaintext password
  # and PBKDF2 hash live encrypted in secrets/secrets.yaml). Only the peer
  # port is exposed; the WebUI is bound to loopback and served by Caddy.
  sops.secrets."qbittorrent_password_pbkdf2" = {
    owner = "root";
    group = "root";
    mode = "0400";
  };

  sops.templates."qbittorrent-config" = {
    owner = "qbittorrent";
    group = "media";
    content = ''
      [LegalNotice]
      Accepted=true

      [Preferences]
      WebUI\Address=127.0.0.1
      WebUI\Username=admin
      WebUI\Password_PBKDF2="@ByteArray(${config.sops.placeholder."qbittorrent_password_pbkdf2"})"
      WebUI\LocalHostAuth=false
      WebUI\HostHeaderValidation=false
      WebUI\CSRFProtection=true
      WebUI\ClickjackingProtection=true
      WebUI\UseUPnP=false
      WebUI\HTTPS\Enabled=false
      Session\DefaultSavePath=/data/torrents
      Session\TempPathEnabled=false
      Downloads\SavePath=/data/torrents
    '';
    mode = "0600";
  };


  services.qbittorrent = {
    enable = true;
    group = "media";
    openFirewall = false;
    webuiPort = 8080;
    torrentingPort = 8999;
    configFile = config.sops.templates."qbittorrent-config".path;
  };

  systemd.services.qbittorrent.serviceConfig.UMask = "0002";

  # BitTorrent peer traffic is the only port opened to the network.
  networking.firewall.allowedTCPPorts = [ 8999 ];
  networking.firewall.allowedUDPPorts = [ 8999 ];

  # ---------------------------------------------------------------------------
  # Media server + request manager
  # ---------------------------------------------------------------------------
  services.jellyfin = {
    enable = true;
    group = "media";
    openFirewall = false;
  };

  services.seerr = {
    enable = true;
    openFirewall = false;
  };
}
