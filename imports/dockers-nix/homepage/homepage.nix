{ pkgs, ... }:


{

  imports = [
    ./services.nix
  ];

  services.homepage-dashboard = {
    enable = true;
    listenPort = 8032;
    allowedHosts = "home.meulab.top";
  };



}
