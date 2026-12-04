{ config, grafana, ... }:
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

  scottylabs.observability.alerts.rules = [
    {
      name = "symbolon-logins-failing";
      source = grafana.thresholdAlert {
        name = "symbolon-logins-failing";
        uid = "infra-symbolon-logins-failing";
        title = "University logins failing";
        datasource = grafana.lokiDs;
        expr = ''sum by (idp) (count_over_time({unit="symbolon.service"} |= "request failed" | json idp="span.idp", span="span.name" | span="acs" | idp!="" [1h]))'';
        threshold = 2;
        severity = "warning";
        summary = "Symbolon failed {{ $values.A.Value }} logins from {{ $labels.idp }} in the last hour";
        duration = "0s";
        from = 3600;
        noData = "OK";
      };
    }
    {
      name = "symbolon-logins-abandoned";
      source = grafana.thresholdAlert {
        name = "symbolon-logins-abandoned";
        uid = "infra-symbolon-logins-abandoned";
        title = "University logins not completing";
        datasource = grafana.lokiDs;
        expr = ''
          count by (idp) (sum by (idp, session) (count_over_time({unit="symbolon.service"} |= "abandoned at identity provider" | json idp="fields.idp", session="fields.session" [1d])))
          unless
          sum by (idp) (count_over_time({unit="symbolon.service"} |= "forwarding assertion" | json idp="span.idp" [1d]))
        '';
        threshold = 1;
        severity = "warning";
        summary = "No logins through {{ $labels.idp }} completed in the last day ({{ $values.A.Value }} attempts)";
        duration = "0s";
        from = 86400;
        noData = "OK";
      };
    }
  ];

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
