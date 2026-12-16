{ inputs, ... }:
let
  vendor = inputs.infrastructure-vendor.falcon-sensor;
in
{
  flake.modules.nixos.falcon-sensor =
    { config, ... }:

    {
      imports = [ inputs.falcon-sensor.nixosModules.default ];

      nixpkgs.config.allowUnfreePackages = [ "falcon-sensor" ];

      sops.secrets.falcon-sensor = {
        sopsFile = ../../secrets/all.yaml;
        restartUnits = [ "falcon-sensor.service" ];
      };

      services.falcon-sensor = {
        enable = true;
        inherit (vendor) srcs;
        environmentFile = config.sops.secrets.falcon-sensor.path;
      };
    };

  flake.modules.darwin.falcon-sensor =
    { config, ... }:

    {
      imports = [ inputs.falcon-sensor.darwinModules.default ];

      sops.secrets.falcon-sensor.sopsFile = ../../secrets/all.yaml;

      services.falcon-sensor = {
        enable = true;
        src = vendor.darwin;
        environmentFile = config.sops.secrets.falcon-sensor.path;
      };
    };
}
