{ config, pkgs, ... }:

{
  sops.secrets."searxng.env" = {
    sopsFile = ../../secrets/searxng.env;
    format = "dotenv";
    key = "";
  };

  services.searx = {
    enable = true;
    # Garante que está usando o SearXNG (fork ativo) em vez do Searx antigo
    package = pkgs.searxng;

    environmentFile = config.sops.secrets."searxng.env".path;

    settings = {
      server = {
        port = 8888;
        bind_address = "127.0.0.1"; # Libera acesso pela rede local
        # Troque por uma chave aleatória (ou use sops-nix com environmentFile)
        secret_key = "@searxng_secret_password@";
        limiter = false; # Desativa limite de requisições (ideal para uso próprio/Open WebUI)
      };

      # Libera JSON além de HTML (obrigatório para conectar no Open WebUI!)
      search.formats = [ "html" "json" ];
    };
  };

  # Abre a porta 8888 no firewall
  networking.firewall.allowedTCPPorts = [ 8888 ];
}
