{ config, grafana, ... }:
let
  inherit (config.flake.dns.build.terrier) auth;
  inherit (config.flake.dns.org.scottylabs) idp;
  terrierRealm = "https://${idp.FQDN}/realms/terrier";
in
{
  flake.dns.build.terrier.auth = {
    HOST = "scottylabs-infra-01";
    PROXY.port = 8443;
    STATE = "symbolon";
    COMMENT = "Symbolon SAML gateway";
    PROBE.path = "/saml/metadata";
  };

  flake.modules.nixos.scottylabs-infra-01 =
    { inputs, ... }:

    {
      imports = [
        inputs.symbolon.nixosModules.default
      ];

      services.symbolon = {
        enable = true;
        inherit (auth.PROXY) port;
        baseUrl = "https://${auth.FQDN}";
        entityId = "https://${auth.FQDN}/saml/idp";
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
}
