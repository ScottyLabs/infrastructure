{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) oauth;
in
{
  flake.dns.org.scottylabs.oauth = {
    HOST = "scottylabs-deploy-01";
    PROXY.port = 8090;
    STATE = "ricochet";
    COMMENT = "Ricochet OAuth callback relay";
    PROBE.path = "/healthz";
  };

  flake.modules.nixos.scottylabs-deploy-01 =
    { inputs, ... }:

    {
      imports = [
        inputs.ricochet.nixosModules.default
      ];

      services.ricochet = {
        enable = true;
        package = inputs.ricochet.packages.x86_64-linux.ricochet;
        bind = oauth.PROXY.address;
        allowedHosts = [ "*.scottylabs.net" ];
        # Kennel-published custom domains allowed as return_to targets
        allowedHostsFile = "/run/kennel/custom-domains";
      };
    };
}
