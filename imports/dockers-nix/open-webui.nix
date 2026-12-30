# Modulo NixOS 26.11: Open WebUI executado como contêiner Podman.
# Fica na rede Podman "ai", a mesma do SearXNG, sem portas publicadas no host.
# O acesso externo é somente via Caddy (ai.meulab.top).

{ ... }:
{
  virtualisation.oci-containers = {
    backend = "podman";

    containers.open-webui = {
      image = "ghcr.io/open-webui/open-webui:main";
      pull = "newer";
      autoStart = true;

      # Volume nomeado: mantém banco de dados, usuários, conversas e arquivos.
      volumes = [ "open-webui:/app/backend/data" ];

      # Mantém a chave de sessão dentro do volume persistente após recriações.
      # SearXNG é acessado pelo DNS interno da rede "ai".
      environment = {
        WEBUI_SECRET_KEY_FILE = "/app/backend/data/.webui_secret_key";
        ENABLE_WEB_SEARCH = "True";
        WEB_SEARCH_ENGINE = "searxng";
        SEARXNG_QUERY_URL = "http://searxng:8888/search?q=<query>";
      };

      log-driver = "journald";
      extraOptions = [
        "--network=ai"
        "--ip=10.89.10.11"
        "--network-alias=open-webui"
      ];
    };
  };

  systemd.services."podman-open-webui" = {
    after = [ "podman-network-ai.service" "podman-searxng.service" ];
    requires = [ "podman-network-ai.service" "podman-searxng.service" ];
  };
}
