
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

      background = {
        image = "/images/homelab-wallpaper.jpg";
        blur = "sm";
        saturate = 100;
        brightness = 50;
        opacity = 50;
      };
    };

    services = [
      {
        "Services" = [
          {
            "OxiBooru" = {
              icon = "mdi-image-multiple";
              href = "https://oxibooru.meulab.top";
              description = "Image Gallery";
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
            "Monitoring (Grafana)" = {
              icon = "si-grafana";
              href = "https://monitoring.meulab.top";
              description = "System Monitoring and Dashboards";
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
    ];

    widgets = [
      {
        resources = {
          cpu = true;
          memory = true;
          disk = "/";
        };
      }
    ];
  };
}
