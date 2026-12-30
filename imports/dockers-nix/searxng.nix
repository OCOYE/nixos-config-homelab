# SearXNG executado como contêiner Podman na rede compartilhada "ai".
# Sem portas publicadas no host: o acesso externo é somente via Caddy
# (search.meulab.top) e o Open WebUI acessa por http://searxng:8888.

{ config, pkgs, ... }:

{
  sops.secrets."searxng-secret" = {
    sopsFile = ../../secrets/searxng.env;
    format = "dotenv";
    key = "searxng_secret_password";
  };

  # settings.yml é renderizado em runtime pelo sops-nix para não colocar o
  # segredo no store do Nix. O template fica legível pelo usuário do contêiner.
  sops.templates."searxng-settings.yml" = {
    content = ''
      use_default_settings: true
      server:
        port: 8888
        bind_address: "0.0.0.0"
        secret_key: "${config.sops.placeholder."searxng-secret"}"
        limiter: false
      search:
        formats:
          - html
          - json
    '';
    mode = "0444";
  };

  # Rede Podman compartilhada entre SearXNG e Open WebUI.
  systemd.services."podman-network-ai" = {
    unitConfig.Description = "Rede Podman compartilhada ai (SearXNG + Open WebUI)";
    path = [ pkgs.podman ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStop = "podman network rm -f ai";
    };
    script = ''
      podman network inspect ai || podman network create \
        --subnet 10.89.10.0/24 --gateway 10.89.10.1 ai
    '';
    wantedBy = [ "multi-user.target" ];
  };

  virtualisation.oci-containers.containers.searxng = {
    image = "docker.io/searxng/searxng:latest";
    pull = "newer";
    autoStart = true;

    volumes = [
      "${config.sops.templates."searxng-settings.yml".path}:/etc/searxng/settings.yml:ro"
    ];

    # A imagem oficial usa 8080 por padrão e sobrescreve o settings.yml;
    # forçamos 8888 para bater com o Caddy e o Open WebUI.
    environment = {
      SEARXNG_PORT = "8888";
    };

    log-driver = "journald";
    extraOptions = [
      "--network=ai"
      "--ip=10.89.10.10"
      "--network-alias=searxng"
    ];
  };

  systemd.services."podman-searxng" = {
    after = [ "podman-network-ai.service" ];
    requires = [ "podman-network-ai.service" ];
  };
}
