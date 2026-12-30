{ config, pkgs, ... }:

{
  # 1. Declara o segredo e dá permissão de leitura para o usuário do Caddy
  sops.secrets."caddy_env" = {
    owner = config.services.caddy.user;
    group = config.services.caddy.group;
    mode = "0400";
  };

  services.caddy = {
    enable = true;

    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/cloudflare@v0.2.4" ];
      hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
    };

    # 2. Aponta direto para o caminho gerado pelo sops-nix (/run/secrets/caddy_env)
    environmentFile = config.sops.secrets."caddy_env".path;

    virtualHosts = {
      "search.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy localhost:8888
      '';

      "monitoring.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy localhost:3000
      '';

      "oxibooru.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy localhost:8040
      '';

      "home.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy localhost:8032
      '';
    };
  };

  networking.firewall.allowedTCPPorts = [ 80 443 ];
}


