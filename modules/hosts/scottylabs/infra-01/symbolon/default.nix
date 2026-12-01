{ config, ... }:
let
  terrierRealm = "https://idp.scottylabs.org/realms/terrier";
in
{
  flake.modules.nixos.scottylabs-infra-01-symbolon =
    { config, inputs, ... }:

    {
      imports = [
        inputs.symbolon.nixosModules.default
      ];

      services.symbolon = {
        enable = true;
        baseUrl = "https://auth.terrier.build";
        entityId = "https://auth.terrier.build/saml/idp";
        idpCertFile = ./idp.pem;
        mdqBaseUrl = "https://mdq.incommon.org";
        federationCertFile = ./inc-md-cert-mdq.pem;
        serviceProviders.${terrierRealm} = {
          acs = "${terrierRealm}/broker/university/endpoint";
          fallback = {
            label = "Continue with Google";
            idp = "google";
            logo = "https://www.gstatic.com/firebasejs/ui/2.0.0/images/auth/google.svg";
          };
        };
      };

      systemd.services.symbolon.vault.infraSecrets.idp-key = {
        path = "symbolon";
        key = "IDP_KEY";
      };

      services.caddy.virtualHosts."auth.terrier.build".extraConfig = ''
        reverse_proxy 127.0.0.1:${toString config.services.symbolon.port}
      '';
    };

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.symbolon = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/symbolon.tfstate";
            dns.auth = {
              zone = "terrier.build";
              name = "auth";
              tunnel = "scottylabs-infra-01";
              comment = "Symbolon SAML gateway";
            };
          }
        ];
      };
    };
}
