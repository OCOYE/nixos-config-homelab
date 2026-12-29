{ config, pkgs, ... }:

{
  services.searx = {
    enable = true;
    # Garante que está usando o SearXNG (fork ativo) em vez do Searx antigo
    package = pkgs.searxng;

    settings = {
      server = {
        port = 8888;
        bind_address = "0.0.0.0"; # Libera acesso pela rede local
        # Troque por uma chave aleatória (ou use sops-nix com environmentFile)
        secret_key = "uma-chave-secreta-bem-grande-aqui";
        limiter = false; # Desativa limite de requisições (ideal para uso próprio/Open WebUI)
      };

      # Libera JSON além de HTML (obrigatório para conectar no Open WebUI!)
      search.formats = [ "html" "json" ];
    };
  };

  # Abre a porta 8888 no firewall
  networking.firewall.allowedTCPPorts = [ 8888 ];
}
