{ config, pkgs, ... }:

{
  sops.secrets."opencloud.env" = {
    sopsFile = ../../secrets/opencloud.env;
    format = "dotenv";
    owner = "opencloud";
  };

  systemd.services.opencloud-init-config.serviceConfig.EnvironmentFile =
    config.sops.secrets."opencloud.env".path;

  services.opencloud = {
    enable = true;
    port = 7487;
    package = pkgs.opencloud-production;
    url = "https://cloud.meulab.top";
    address = "127.0.0.1";
    environmentFile = config.sops.secrets."opencloud.env".path;
    environment = {
      PROXY_TLS = "false";
      OC_INSECURE = "true";
      WEB_HTTP_ADDR = "127.0.0.1:9101";
    };
  };
}
