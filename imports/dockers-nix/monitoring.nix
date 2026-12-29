{ config, pkgs, ... }:

{
  # Segredo da senha do admin do Grafana
  sops.secrets."grafana_admin_password" = {
    owner = "grafana";
    group = "grafana";
    mode = "0400";
  };

  # Segredo obrigatório para criptografia interna do banco do Grafana (NixOS 26.05+)
  sops.secrets."grafana_secret_key" = {
    owner = "grafana";
    group = "grafana";
    mode = "0400";
  };

  services.prometheus = {
    enable = true;
    retentionTime = "15d";
    globalConfig.scrape_interval = "30s";

    exporters.node = {
      enable = true;
      enabledCollectors = [ "systemd" ];
    };

    scrapeConfigs = [
      {
        job_name = "homelab";
        static_configs = [{
          targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.node.port}" ];
        }];
      }
    ];
  };

  services.grafana = {
    enable = true;
    settings = {
      server = {
        http_addr = "127.0.0.1";
        http_port = 3000;
        domain = "monitoring.meulab.top";
      };
      security = {
        admin_user = "admin";
        admin_password = "$__file{${config.sops.secrets."grafana_admin_password".path}}";
        secret_key = "$__file{${config.sops.secrets."grafana_secret_key".path}}";
      };
    };
  };
}
