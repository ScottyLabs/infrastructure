{ config, data, ... }:
{
  flake.modules.nixos.scottylabs-deploy-01-ricochet =
    { inputs, ... }:

    {
      imports = [
        inputs.ricochet.nixosModules.default
      ];

      services.ricochet = {
        enable = true;
        package = inputs.ricochet.packages.x86_64-linux.ricochet;
        bind = "127.0.0.1:${toString data.ports.ricochet}";
        allowedHosts = [ "*.scottylabs.net" ];
        # Kennel-published custom domains allowed as return_to targets
        allowedHostsFile = "/run/kennel/custom-domains";
      };

      services.caddy.virtualHosts."oauth.scottylabs.org".extraConfig = ''
        reverse_proxy 127.0.0.1:${toString data.ports.ricochet}
      '';
    };

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.ricochet = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/ricochet.tfstate";
            dns.oauth = {
              name = "oauth";
              tunnel = "scottylabs-deploy-01";
              comment = "Ricochet OAuth callback relay";
            };
          }
        ];
      };
    };
}
