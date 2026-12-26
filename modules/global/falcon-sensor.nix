{ inputs, lib, ... }:
let
  vendor = inputs.infrastructure-vendor.falcon-sensor;
in
{
  dns.node =
    { config, ... }:
    {
      SECRETS.falcon-sensor = lib.mkIf (config.SYSTEM != null) {
        file = "all";
        restartUnits = lib.optional (!config.SYSTEM.isDarwin) "falcon-sensor.service";
      };
    };

  flake.modules.nixos.global =
    { config, ... }:

    {
      imports = [ inputs.falcon-sensor.nixosModules.default ];

      nixpkgs.config.allowUnfreePackages = [ "falcon-sensor" ];

      services.falcon-sensor = {
        enable = true;
        inherit (vendor) srcs;
        environmentFile = config.sops.secrets.falcon-sensor.path;
      };
    };

  flake.modules.darwin.global =
    { config, ... }:

    {
      imports = [ inputs.falcon-sensor.darwinModules.default ];

      services.falcon-sensor = {
        enable = true;
        src = vendor.darwin;
        environmentFile = config.sops.secrets.falcon-sensor.path;
      };
    };
}
