{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) garage kennel s3;
in
{
  flake.dns.org.scottylabs.kennel.s3 = {
    HOST = "scottylabs-deploy-01";
    PROXY = { inherit (s3.PROXY) port; };
    STATE = "kennel";
    COMMENT = "Kennel per-deployment garage S3 API";
    PROBE.status = 403;
    METRICS.garage.port = garage.PROXY.port;
    SECRETS.garage.restartUnits = [ "garage.service" ];
  };

  # Backs kennel's per-deployment object storage
  flake.modules.nixos.scottylabs-deploy-01.scottylabs.garage.domain = kennel.s3.FQDN;
}
