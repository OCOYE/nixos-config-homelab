{ config, pkgs, ... }:

{
  sops.secrets."caddy_env" = {
    owner = config.services.caddy.user;
    group = config.services.caddy.group;
    mode = "0400";
  };

  services.caddy = {
    enable = true;
    # IMPORTANTE: false mantém as portas 80 e 443 fechadas na rede local
    # O acesso continuará funcionando normalmente via interface 'tailscale0'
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
    };
  };
}
