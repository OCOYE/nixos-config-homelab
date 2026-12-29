{ config, pkgs, lib, ... }:

let
  # Baixa o JSON oficial do Node Exporter Full (ID 1860, revisão 37) de forma reprodutível
  nodeExporterDashboard = pkgs.fetchurl {
    url = "https://grafana.com/api/dashboards/1860/revisions/37/download";
    sha256 = "sha256-1DE1aaanRHHeCOMWDGdOS1wBXxOF84UXAjJzT5Ek6mM="; # O Nix vai informar o hash exato na primeira tentativa
  };
in
{
  # Segredos gerenciados pelo sops-nix
  sops.secrets."grafana_admin_password" = {
    owner = "grafana";
    group = "grafana";
    mode = "0400";
  };

  sops.secrets."grafana_secret_key" = {
    owner = "grafana";
    group = "grafana";
    mode = "0400";
  };

  # Coletor de métricas Prometheus (enxuto para 4GB de RAM)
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

  # Painel visual Grafana + Provisioning declarativo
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

    # Provisioning: configura Data Source e Dashboards automaticamente via código
    provision = {
      enable = true;

      datasources.settings.datasources = [
        {
          name = "Prometheus";
          type = "prometheus";
          access = "proxy";
          url = "http://127.0.0.1:${toString config.services.prometheus.port}";
          isDefault = true;
        }
      ];

      dashboards.settings.providers = [
        {
          name = "Homelab Dashboards";
          options.path = pkgs.runCommand "grafana-dashboards" {} ''
            mkdir -p $out
            cp ${nodeExporterDashboard} $out/node-exporter-full.json
          '';
        }
      ];
    };
  };
}

