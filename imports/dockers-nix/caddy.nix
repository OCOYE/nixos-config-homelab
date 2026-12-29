{ config, pkgs, ... }:

{
  services.caddy = {
    enable = true;

    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/cloudflare@v0.2.4" ];
      hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
    };

    environmentFile = "/etc/secrets/caddy.env";

    virtualHosts = {
      "search.meulab.top".extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }
        reverse_proxy localhost:8888
      '';
    };
  };

  networking.firewall.allowedTCPPorts = [ 80 443 ];
}

