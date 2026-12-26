{ config, keycloak, ... }:
let
  obs = config.scottylabs.observability;
  site = config.flake.dns.org.scottylabs.grafana;
in
{
  flake.dns.org.scottylabs.grafana = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 3000;
      anubis = true;
    };
    STATE = "observability";
    COMMENT = "Grafana observability frontend";
    PROBE.path = "/api/health";
    OIDC = {
      name = "Grafana";
      redirects = [ "/login/generic_oauth" ];
    };
    METRICS.grafana = { };
  };

  flake.modules.nixos.scottylabs-infra-01 =
    { config, pkgs, ... }:

    let
      renderSource =
        ext: item:
        if builtins.isAttrs item.source then
          pkgs.writeText "${item.name}.${ext}" (builtins.toJSON item.source)
        else
          item.source;

      dashboardsDir = pkgs.linkFarm "grafana-dashboards" (
        map (d: {
          name = "${d.folder}/${d.name}.json";
          path = renderSource "json" d;
        }) obs.dashboards
      );

      alertDir =
        kind: items:
        pkgs.linkFarm "grafana-alerts-${kind}" (
          map (a: {
            name = "${a.name}.yaml";
            path = renderSource "yaml" a;
          }) items
        );
    in
    {
      scottylabs.backup.sqlite.grafana = config.services.grafana.settings.database.path;

      services.grafana = {
        enable = true;

        settings = {
          server = {
            http_addr = "127.0.0.1";
            http_port = site.PROXY.port;
            root_url = "https://${site.FQDN}";
            domain = site.FQDN;
          };

          analytics.reporting_enabled = false;

          security.secret_key = "$__file{/run/credentials/grafana.service/secretkey}";

          users = {
            allow_sign_up = false;
            allow_org_create = false;
            auto_assign_org = true;
            auto_assign_org_role = "Viewer";
            viewers_can_edit = true;
          };

          auth = {
            disable_login_form = true;
            oauth_auto_login = true;
          };

          "auth.basic".enabled = false;

          "auth.jwt" = {
            enabled = true;
            header_name = "X-JWT-Assertion";
            jwk_set_url = "${keycloak.issuer}/protocol/openid-connect/certs";
            expect_claims = builtins.toJSON {
              iss = keycloak.issuer;
              aud = "grafana";
              azp = "collar";
            };
            username_claim = "email";
            email_claim = "email";
            auto_sign_up = true;
            role_attribute_path = "contains(groups[*], '/projects/devops/admins') && 'GrafanaAdmin' || 'Viewer'";
            role_attribute_strict = true;
            allow_assign_grafana_admin = true;
            url_login = false;
          };

          "auth.generic_oauth" = {
            enabled = true;
            name = "Keycloak";
            client_id = "grafana";
            client_secret = "$__file{/run/credentials/grafana.service/oidc}";
            scopes = "openid profile email";
            auth_url = "${keycloak.issuer}/protocol/openid-connect/auth";
            token_url = "${keycloak.issuer}/protocol/openid-connect/token";
            api_url = "${keycloak.issuer}/protocol/openid-connect/userinfo";
            use_pkce = true;
            tls_skip_verify_insecure = false;
            login_attribute_path = "email";
            allow_assign_grafana_admin = true;
            role_attribute_path = "contains(groups[*], '/projects/devops/admins') && 'GrafanaAdmin' || 'Viewer'";
            role_attribute_strict = true;
          };
        };

        provision = {
          enable = true;

          datasources.settings.datasources = [
            {
              name = "Prometheus";
              type = "prometheus";
              uid = "prometheus";
              url = "http://localhost:${toString config.services.prometheus.port}";
              isDefault = true;
            }
            {
              name = "Loki";
              type = "loki";
              uid = "loki";
              url = "http://localhost:${toString config.services.loki.configuration.server.http_listen_port}";
              jsonData.derivedFields = [
                {
                  datasourceUid = "tempo";
                  matcherRegex = "trace_id=(\\w+)";
                  name = "TraceID";
                  url = "\${__value.raw}";
                }
              ];
            }
            {
              name = "Tempo";
              type = "tempo";
              uid = "tempo";
              url = "http://localhost:${toString config.services.tempo.settings.server.http_listen_port}";
              jsonData = {
                tracesToLogsV2 = {
                  datasourceUid = "loki";
                  spanStartTimeShift = "-1m";
                  spanEndTimeShift = "1m";
                  tags = [
                    {
                      key = "service.name";
                      value = "service_name";
                    }
                  ];
                };
              };
            }
          ];

          dashboards.settings.providers = [
            {
              name = "scottylabs";
              type = "file";
              updateIntervalSeconds = 30;
              allowUiUpdates = false;
              disableDeletion = true;
              options = {
                path = dashboardsDir;
                foldersFromFilesStructure = true;
              };
            }
          ];

          alerting = {
            rules.path = alertDir "rules" obs.alerts.rules;
            contactPoints.path = alertDir "contact-points" obs.alerts.contactPoints;
            policies.path = alertDir "policies" obs.alerts.policies;
          };
        };
      };
    };
}
