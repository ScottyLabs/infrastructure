{
  flake.modules.nixos.scottylabs-deploy-01-garage =
    { config, ... }:

    {
      # Backs kennel's per-deployment object storage
      scottylabs.garage = {
        enable = true;
        domain = "s3.kennel.scottylabs.org";
        environmentFile = config.sops.secrets.garage.path;
      };

      sops.secrets.garage = {
        restartUnits = [ "garage.service" ];
        mode = "0400";
      };
    };
}
