{ ... }:

{
  services.homepage-dashboard = {
    settings = {
      title = "Homelab";
      headerStyle = "clean";
    };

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

