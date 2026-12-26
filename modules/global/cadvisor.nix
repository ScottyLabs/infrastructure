{ lib, ... }:
let
  port = 4194;
in
{
  dns.node =
    { config, ... }:
    {
      config.METRICS = lib.mkIf (config.SYSTEM != null && !config.SYSTEM.isDarwin) {
        cadvisor = { inherit port; };
      };
    };

  flake.modules.nixos.global.services.cadvisor = {
    enable = true;
    # Only allowed over Tailscale
    listenAddress = "0.0.0.0";
    inherit port;
  };
}
