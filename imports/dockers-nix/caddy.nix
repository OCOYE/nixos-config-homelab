{ config, pkgs, ... }:

{
  sops.secrets."caddy_env" = {
    owner = config.services.caddy.user;
    group = config.services.caddy.group;
    mode = "0400";
  };

  services.caddy = {
    enable = true;
    # IMPORTANT: false keeps ports 80 and 443 closed on the local network.
    # Access still works normally through the 'tailscale0' interface.
    openFirewall = false;

    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/cloudflare@v0.2.4" ];
      hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
    };

    environmentFile = config.sops.secrets."caddy_env".path;

    virtualHosts = {
      "search.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 10.89.10.10:8888
      '';

      "monitoring.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:3000
      '';

      "cloud.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:7487
      '';

      "home.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:8032
      '';

      "ai.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 10.89.10.11:8080
      '';
   
      "photo.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:2283
      '';

      "booru.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:8455
      '';

      "monloader.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:8456
      '';

      # Native *arr stack (imports/dockers-nix/arr/arr.nix). All upstreams are
      # bound to loopback and their firewall ports are closed; Caddy is the only
      # entry point. qBittorrent keeps the original Host header (Caddy's default)
      # and has HostHeaderValidation disabled in its config for that reason.
      "prowlarr.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:9696
      '';

      "radarr.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:7878
      '';

      "sonarr.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:8989
      '';

      "bazarr.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:6767
      '';

      "qbittorrent.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:8080
      '';

      "jellyfin.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:8096
      '';

      "seerr.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy 127.0.0.1:5055
      '';
    };
  };
}
