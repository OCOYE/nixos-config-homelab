{ pkgs, ... }:

let
  wallpaper = builtins.path {
    path = ./Wallpapers;
    name = "homepage-wallpapers";
  };

  homepagePackage = pkgs.homepage-dashboard.overrideAttrs (oldAttrs: {
    postInstall = (oldAttrs.postInstall or "") + ''
      mkdir -p $out/share/homepage/public/images

      ln -sf "${wallpaper}/wallhaven-1ky5m9 [wallhaven-1ky5m9].jpg" \
        "$out/share/homepage/public/images/homelab-wallpaper.jpg"
    '';
  });
in
{
  services.homepage-dashboard = {
    package = homepagePackage;

    settings = {
      title = "Homelab";
      headerStyle = "clean";
      statusStyle = "dot";

      background = {
        image = "/images/homelab-wallpaper.jpg";
        blur = "sm";
        saturate = 100;
        brightness = 50;
        opacity = 50;
      };

      layout = [
        {
          "Cloud & AI" = {
            style = "row";
            columns = 1;
          };
        }
        {
          "Media & Gallery" = {
            style = "row";
            columns = 1;
          };
        }
        {
          "Infra & Utilities" = {
            style = "row";
            columns = 1;
          };
        }
        {
          "Automation (*arr)" = {
            style = "row";
            columns = 1;
          };
        }
      ];
    };

    services = [
      {
        "Cloud & AI" = [
          {
            "OpenCloud" = {
              icon = "opencloud";
              href = "https://cloud.meulab.top";
              description = "Cloud Storage and Collaboration";
            };
          }
          {
            "Immich" = {
              icon = "immich";
              href = "https://photo.meulab.top";
              description = "Photo and Video Backup";
            };
          }
          {
            "OpenWebUI" = {
              icon = "open-webui";
              href = "https://ai.meulab.top";
              description = "AI Chat Interface";
            };
          }
          {
            "SearXNG" = {
              icon = "si-searxng";
              href = "https://search.meulab.top";
              description = "Privacy-focused Metasearch Engine";
            };
          }
        ];
      }

      {
        "Media & Gallery" = [
          {
            "Jellyfin" = {
              icon = "jellyfin";
              href = "https://jellyfin.meulab.top";
              description = "Media Server";
            };
          }
          {
            "Seerr" = {
              icon = "jellyseerr";
              href = "https://seerr.meulab.top";
              description = "Media Requests";
            };
          }
          {
            "Monbooru" = {
              icon = "mdi-image-multiple";
              href = "https://booru.meulab.top";
              description = "Image Booru Gallery";
            };
          }
        ];
      }

      {
        "Infra & Utilities" = [
          {
            "Monitoring (Grafana)" = {
              icon = "si-grafana";
              href = "https://monitoring.meulab.top";
              description = "System Monitoring and Dashboards";
            };
          }
          {
            "qBittorrent" = {
              icon = "qbittorrent";
              href = "https://qbittorrent.meulab.top";
              description = "Torrent Client";
            };
          }
          {
            "Monloader" = {
              icon = "mdi-cloud-download";
              href = "https://monloader.meulab.top";
              description = "Media Downloader";
            };
          }
        ];
      }

      {
        "Automation (*arr)" = [
          {
            "Prowlarr" = {
              icon = "prowlarr";
              href = "https://prowlarr.meulab.top";
              description = "Indexer Manager";
            };
          }
          {
            "Radarr" = {
              icon = "radarr";
              href = "https://radarr.meulab.top";
              description = "Movie Management";
            };
          }
          {
            "Sonarr" = {
              icon = "sonarr";
              href = "https://sonarr.meulab.top";
              description = "TV Series Management";
            };
          }
          {
            "Bazarr" = {
              icon = "bazarr";
              href = "https://bazarr.meulab.top";
              description = "Subtitle Management";
            };
          }
        ];
      }
    ];

    widgets = [
      {
        resources = {
          cpu = true;
          memory = true;
          disk = "/";
        };
      }
      {
        search = {
          provider = "custom";
          url = "https://search.meulab.top";
          target = "_blank";
        };
      }
      {
        datetime = {
          text_size = "xl";
          format = {
            timeStyle = "short";
            dateStyle = "short";
          };
        };
      }
    ];
  };
}
