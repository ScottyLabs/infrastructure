{
  config,
  inputs,
  grafana,
  keycloak,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) litellm;

  # Leaves out bots trying invalid API keys
  failures = "sum(increase(litellm_proxy_failed_requests_metric_total{exception_status!~\"401|403|404\"}[15m]))";
  requests = "sum(increase(litellm_proxy_total_requests_metric_total{status_code!~\"401|403|404\"}[15m]))";
in
{
  flake.dns.org.scottylabs.litellm = {
    HOST = "scottylabs-infra-01";
    PROXY.port = 4000;
    STATE = "litellm";
    COMMENT = "LiteLLM AI gateway fronting cli-proxy-api";
    PROBE.path = "/health/liveliness";
    SECRETS.typesafe-api-key.restartUnits = [ "litellm.service" ];
    OIDC = {
      name = "LiteLLM";
      redirects = [ "/sso/callback" ];
    };
    METRICS.litellm = {
      path = "/metrics/";
      authorization.credentials_file = "/run/credentials/prometheus.service/litellmmetrics";
    };
  };

  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      cliProxyApi = "http://127.0.0.1:${toString config.services.cliproxyapi.settings.port}";

      model = adapter: apiBase: id: {
        model_name = id;
        litellm_params = {
          model = "${adapter}/${id}";
          api_base = apiBase;
          api_key = "os.environ/CLI_PROXY_API_KEY";
        };
      };
      # LiteLLM appends /v1/messages itself
      anthropic = model "anthropic" cliProxyApi;
      openai = model "openai" "${cliProxyApi}/v1";
      xai = model "xai" "${cliProxyApi}/v1";

      credentials = "/run/credentials/litellm.service";
      oidcEndpoint = "${keycloak.issuer}/protocol/openid-connect";
      # Members get proxy_admin, everyone else is denied login
      adminGroup = "/projects/devops/admins";
      envFile = "/run/litellm/env";
      databaseUrl = "postgresql://litellm@localhost/litellm?host=/run/postgresql";
      composeEnvScript = pkgs.writeShellScript "compose-litellm-env" ''
        set -eu
        umask 0077
        {
          printf 'LITELLM_MASTER_KEY=%s\n' "$(cat ${credentials}/master)"
          printf 'LITELLM_SALT_KEY=%s\n' "$(cat ${credentials}/salt)"
          printf 'GENERIC_CLIENT_SECRET=%s\n' "$(cat ${credentials}/oidc)"
          printf 'CLI_PROXY_API_KEY=%s\n' "$(cat ${credentials}/cliproxy)"
          printf 'TYPESAFE_API_KEY=%s\n' "$(cat "$CREDENTIALS_DIRECTORY/typesafe")"
        } > ${envFile}
      '';
      expressionPkg = pkgs.python313Packages.buildPythonPackage {
        pname = "expression";
        version = "5.7.0";
        format = "wheel";
        src = pkgs.fetchurl {
          url = "https://files.pythonhosted.org/packages/07/9d/790e25dcba0b299f9a756ae2dcc52a705be07bd1c3fd54267ade0521bea6/expression-5.7.0-py3-none-any.whl";
          hash = "sha256-2NkDy53cslLb1kYS4ym9hvCddwx4Eur4+cwLn45kgL0=";
        };
        propagatedBuildInputs = [ pkgs.python313Packages.typing-extensions ];
        doCheck = false;
      };
    in
    {
      imports = [ inputs.llm-pkgs.nixosModules.litellm ];

      users.users.litellm = {
        isSystemUser = true;
        group = "litellm";
        home = "/var/lib/litellm";
      };
      users.groups.litellm = { };

      services.litellm = {
        enable = true;
        host = "127.0.0.1";
        inherit (litellm.PROXY) port;
        environmentFile = envFile;

        environment = {
          SCARF_NO_ANALYTICS = "True";
          DO_NOT_TRACK = "True";
          ANONYMIZED_TELEMETRY = "False";

          PROXY_BASE_URL = "https://${litellm.FQDN}";
          DATABASE_URL = databaseUrl;

          GENERIC_CLIENT_ID = "litellm";
          GENERIC_AUTHORIZATION_ENDPOINT = "${oidcEndpoint}/auth";
          GENERIC_TOKEN_ENDPOINT = "${oidcEndpoint}/token";
          GENERIC_USERINFO_ENDPOINT = "${oidcEndpoint}/userinfo";
          GENERIC_SCOPE = "openid email profile";
          GENERIC_INCLUDE_CLIENT_CREDENTIALS = "false";

          GENERIC_USER_ID_ATTRIBUTE = "sub";
          GENERIC_USER_EMAIL_ATTRIBUTE = "email";
          GENERIC_USER_DISPLAY_NAME_ATTRIBUTE = "name";
          GENERIC_USER_FIRST_NAME_ATTRIBUTE = "given_name";
          GENERIC_USER_LAST_NAME_ATTRIBUTE = "family_name";

          GENERIC_ROLE_MAPPINGS_GROUP_CLAIM = "groups";
          GENERIC_ROLE_MAPPINGS_ROLES = builtins.toJSON {
            proxy_admin = [ adminGroup ];
          };
          GENERIC_ROLE_MAPPINGS_DEFAULT_ROLE = "internal_user";

          # Redirect the login form straight to Keycloak
          AUTO_REDIRECT_UI_LOGIN_TO_SSO = "true";

          PYTHONPATH = "${expressionPkg}/lib/python3.13/site-packages";
        };

        settings = {
          model_list =
            map anthropic [
              "claude-fable-5-2"
              "claude-opus-5-6"
              "claude-sonnet-5-6"
              "claude-haiku-5-5"
            ]
            ++ map openai [
              "gpt-6.3-astra"
              "gpt-6.2-sol"
              "gpt-6.1-terra"
              "gpt-6-luna"
              "codex-auto-review"
            ]
            ++ map xai [
              "grok-4.7"
              "grok-4.7-build-fast"
            ];

          general_settings = {
            database_url = databaseUrl;
            allow_user_auth = true;
            ui_access_mode = {
              type = "restricted_sso_group";
              restricted_sso_group = adminGroup;
              sso_group_jwt_field = "groups";
            };
          };

          litellm_settings = {
            drop_params = true;
            callbacks = [ "prometheus" ];
          };
        };
      };

      systemd.services.litellm = {
        vault.infraSecrets = {
          # Also used by governance to create team keys
          master = {
            path = "litellm-master-key";
            key = "MASTER_KEY";
          };
          # Rotating it invalidates every virtual key
          salt = {
            path = "litellm-salt-key";
            key = "SALT_KEY";
          };
          oidc = {
            path = "litellm-oidc";
            key = "CLIENT_SECRET";
          };
          cliproxy = {
            path = "cli-proxy-api-key";
            key = "API_KEY";
          };
        };
        after = [ "postgresql.target" ];
        wants = [ "postgresql.target" ];
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "litellm";
          Group = "litellm";
          LoadCredential = [ "typesafe:${config.sops.secrets.typesafe-api-key.path}" ];
          EnvironmentFile = lib.mkForce [ "-${envFile}" ];
          ExecStartPre = lib.mkBefore [ composeEnvScript ];
        };
      };

      services.caddy.virtualHosts.${litellm.FQDN}.extraConfig = "redir / /ui/";

      systemd.services.prometheus.vault.infraSecrets.litellmmetrics = {
        path = "litellm-master-key";
        key = "MASTER_KEY";
      };

      scottylabs.postgresql.databases = [ "litellm" ];
    };

  scottylabs.observability = {
    dashboards = [
      {
        folder = "infra";
        name = "litellm";
        source = grafana.dashboard {
          title = "LiteLLM";
          uid = "infra-litellm";
          from = "now-6h";
          panels = [
            (grafana.stat {
              title = "Up";
              pos = {
                h = 6;
                w = 6;
                x = 0;
                y = 0;
              };
              targets = [ (grafana.target { expr = "up{job=\"litellm\"}"; }) ];
              defaults.mappings = [
                {
                  type = "value";
                  options = {
                    "0" = {
                      text = "DOWN";
                      color = "red";
                    };
                    "1" = {
                      text = "up";
                      color = "green";
                    };
                  };
                }
              ];
            })
            (grafana.stat {
              title = "Requests / sec";
              pos = {
                h = 6;
                w = 6;
                x = 6;
                y = 0;
              };
              targets = [
                (grafana.target { expr = "sum(rate(litellm_proxy_total_requests_metric_total[5m]))"; })
              ];
              defaults.unit = "reqps";
            })
            (grafana.stat {
              title = "Error rate (15m)";
              pos = {
                h = 6;
                w = 6;
                x = 12;
                y = 0;
              };
              targets = [
                (grafana.target {
                  expr = "${failures} / ${requests}";
                })
              ];
              defaults = {
                unit = "percentunit";
                min = 0;
                max = 1;
                thresholds = {
                  mode = "absolute";
                  steps = [
                    {
                      color = "green";
                      value = null;
                    }
                    {
                      color = "yellow";
                      value = 0.05;
                    }
                    {
                      color = "red";
                      value = 0.10;
                    }
                  ];
                };
              };
            })
            (grafana.stat {
              title = "Spend since restart";
              pos = {
                h = 6;
                w = 6;
                x = 18;
                y = 0;
              };
              targets = [ (grafana.target { expr = "sum(litellm_spend_metric_total)"; }) ];
              defaults = {
                unit = "currencyUSD";
                decimals = 2;
              };
            })
            (grafana.timeseries {
              title = "Request rate by model";
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 6;
              };
              targets = [
                (grafana.target {
                  expr = "sum by (requested_model) (rate(litellm_proxy_total_requests_metric_total[5m]))";
                  legend = "{{requested_model}}";
                })
              ];
              defaults = {
                unit = "reqps";
                custom = {
                  stacking = {
                    mode = "normal";
                  };
                };
              };
            })
            (grafana.timeseries {
              title = "Request latency (proxy total)";
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 6;
              };
              targets = [
                (grafana.target {
                  expr = "histogram_quantile(0.50, sum by (le) (rate(litellm_request_total_latency_metric_bucket[5m])))";
                  legend = "p50";
                })
                (grafana.target {
                  expr = "histogram_quantile(0.95, sum by (le) (rate(litellm_request_total_latency_metric_bucket[5m])))";
                  legend = "p95";
                })
                (grafana.target {
                  expr = "histogram_quantile(0.99, sum by (le) (rate(litellm_request_total_latency_metric_bucket[5m])))";
                  legend = "p99";
                })
              ];
              defaults.unit = "s";
            })
            (grafana.timeseries {
              title = "Upstream LLM-API latency p95 by model";
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 14;
              };
              targets = [
                (grafana.target {
                  expr = "histogram_quantile(0.95, sum by (le, model) (rate(litellm_llm_api_latency_metric_bucket[5m])))";
                  legend = "{{model}}";
                })
              ];
              defaults.unit = "s";
            })
            (grafana.timeseries {
              title = "Token throughput";
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 14;
              };
              targets = [
                (grafana.target {
                  expr = "sum(rate(litellm_input_tokens_metric_total[5m]))";
                  legend = "input";
                })
                (grafana.target {
                  expr = "sum(rate(litellm_output_tokens_metric_total[5m]))";
                  legend = "output";
                })
              ];
              defaults.unit = "short";
            })
            (grafana.timeseries {
              title = "Spend rate by team (1h)";
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 22;
              };
              targets = [
                (grafana.target {
                  expr = "sum by (team_alias) (rate(litellm_spend_metric_total[1h]))";
                  legend = "{{team_alias}}";
                })
              ];
              defaults.unit = "currencyUSD";
            })
            (grafana.timeseries {
              title = "Failed requests by exception";
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 22;
              };
              targets = [
                (grafana.target {
                  expr = "sum by (exception_class) (rate(litellm_proxy_failed_requests_metric_total[5m]))";
                  legend = "{{exception_class}}";
                })
              ];
              defaults.unit = "ops";
            })
          ];
        };
      }
    ];
    alerts.rules = [
      {
        name = "litellm-down";
        source = grafana.promAlert {
          name = "litellm";
          uid = "infra-litellm-down";
          title = "LiteLLM down";
          expr = "up{job=\"litellm\"} == bool 0";
          severity = "critical";
          summary = "LiteLLM proxy on infra-01 is not responding to prometheus scrapes; all model traffic is failing";
          duration = "2m";
        };
      }
      {
        name = "litellm-high-error-rate";
        source = grafana.thresholdAlert {
          name = "litellm";
          uid = "infra-litellm-high-error-rate";
          title = "LiteLLM error rate above 10%";
          expr = "${failures} / ${requests} and ${failures} >= 5";
          threshold = 0.10;
          severity = "warning";
          summary = "LiteLLM is returning errors for more than 10% of requests over the last 15 minutes ({{ printf \"%.0f\" (mul $values.A.Value 100.0) }}%)";
          from = 300;
          noData = "OK";
        };
      }
      {
        name = "litellm-upstream-failures";
        source = grafana.thresholdAlert {
          name = "litellm";
          uid = "infra-litellm-upstream-failures";
          title = "LiteLLM upstream failing";
          expr = "sum by (litellm_model_name) (increase(litellm_deployment_failure_responses_total{litellm_model_name!=\"\"}[15m]))";
          threshold = 5;
          severity = "warning";
          summary = "{{ $labels.litellm_model_name }} failed {{ printf \"%.0f\" $values.A.Value }} times in the last 15 minutes; cli-proxy-api may be unhealthy";
          from = 300;
          noData = "OK";
        };
      }
    ];
  };
}
