# Modulo NixOS 26.11: Open WebUI executado como contêiner Podman.
# Importe este arquivo em /etc/nixos/configuration.nix.

{ ... }:
{
  virtualisation.oci-containers = {
    backend = "podman";

    containers.open-webui = {
      image = "ghcr.io/open-webui/open-webui:main";
      pull = "newer";
      autoStart = true;

      # Porta do host 2046 -> porta interna padrão do Open WebUI 8080.
      ports = [ "127.0.0.1:2046:8080" ];

      # Volume nomeado: mantém banco de dados, usuários, conversas e arquivos.
      volumes = [ "open-webui:/app/backend/data" ];

      # Mantém a chave de sessão dentro do volume persistente após recriações.
      environment = {
        WEBUI_SECRET_KEY_FILE = "/app/backend/data/.webui_secret_key";
      };
    };
  };
}
