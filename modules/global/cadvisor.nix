{ data, ... }:
{
  flake.modules.nixos.cadvisor =
    {
      config,
      lib,
      ...
    }:

    let
      cfg = config.scottylabs.cadvisor;
    in
    {
      options.scottylabs.cadvisor.enable = lib.mkEnableOption "cAdvisor per-cgroup resource exporter";

      config = lib.mkIf cfg.enable {
        services.cadvisor = {
          enable = true;
          # Only allowed over Tailscale
          listenAddress = "0.0.0.0";
          port = data.ports.cadvisor;
        };
      };
    };
}
