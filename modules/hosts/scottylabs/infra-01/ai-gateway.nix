{
  config,
  data,
  grafana,
  ...
}:
{
  flake.modules.nixos.scottylabs-infra-01-ai-gateway =
    { config, ... }:

    let
      apiKeyFile = "/run/vault-files/cli-proxy-api-key";
    in
    {
      sops.secrets.cli-proxy-api.restartUnits = [ "cliproxyapi.service" ];

      services.cliproxyapi = {
        enable = true;
        settings = {
          host = "127.0.0.1";
          port = data.ports.cliProxyApi;
          api-keys = [ { _secret = apiKeyFile; } ];
          remote-management = {
            allow-remote = false;
            disable-control-panel = true;
            secret-key._secret = config.sops.secrets.cli-proxy-api.path;
          };
        };
      };

      environment.systemPackages = [ config.services.cliproxyapi.package ];

      services.vault.agents.files.settings.template = [
        {
          contents = ''{{ with secret "secret/data/infra/cli-proxy-api-key" }}{{ .Data.data.API_KEY }}{{ end }}'';
          destination = apiKeyFile;
          perms = "0400";
        }
      ];

      systemd.services.cliproxyapi-key = {
        description = "Wait for vault-agent-files to write the CLIProxyAPI key";
        after = [ "vault-agent-files.service" ];
        requires = [ "vault-agent-files.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          TimeoutStartSec = "2min";
        };
        script = "until [ -s ${apiKeyFile} ]; do sleep 1; done";
      };

      systemd.services.cliproxyapi = {
        after = [ "cliproxyapi-key.service" ];
        requires = [ "cliproxyapi-key.service" ];
      };

      systemd.services.litellm.vault.infraSecrets = {
        master = {
          path = "litellm-master-key";
          key = "MASTER_KEY";
        };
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

      sops.secrets.typesafe-api-key.restartUnits = [ "litellm.service" ];
      systemd.services.litellm.serviceConfig.LoadCredential = [
        "typesafe:${config.sops.secrets.typesafe-api-key.path}"
      ];

      scottylabs.ai-gateway.litellm = {
        enable = true;
        masterKeyFile = "/run/credentials/litellm.service/master";
        saltKeyFile = "/run/credentials/litellm.service/salt";
        oidcClientSecretFile = "/run/credentials/litellm.service/oidc";
        cliProxyApiKeyFile = "/run/credentials/litellm.service/cliproxy";
        models =
          let
            openai = id: {
              name = id;
              upstream = "openai/${id}";
            };
            anthropic = id: {
              name = id;
              upstream = "anthropic/${id}";
              apiBase = config.scottylabs.ai-gateway.litellm.cliProxyApiUrl;
            };
            xai = id: {
              name = id;
              upstream = "xai/${id}";
            };
          in
          map anthropic [
            "claude-fable-5-2"
            "claude-opus-5-5"
            "claude-sonnet-5-5"
            "claude-haiku-5-5"
          ]
          ++ map openai [
            "gpt-6.2-astra"
            "gpt-6.2-sol"
            "gpt-6.1-terra"
            "gpt-6-luna"
            "codex-auto-review"
          ]
          ++ map xai [
            "grok-4.7"
            "grok-4.7-build-fast"
          ];
      };
    };

  scottylabs.observability.alerts.rules = [
    {
      name = "cliproxyapi-refresh-token-rejected";
      source = grafana.thresholdAlert {
        name = "cliproxyapi";
        uid = "infra-cliproxyapi-refresh-token-rejected";
        title = "CLIProxyAPI refresh token rejected";
        datasource = grafana.lokiDs;
        expr = ''sum(count_over_time({unit="cliproxyapi.service"} |= "invalid_grant" [1h]))'';
        threshold = 0;
        severity = "warning";
        summary = "cli-proxy-api on infra-01 had a refresh token rejected and needs a re-login";
        annotations.description = ''
          On infra-01, run `sudo -u cliproxyapi cliproxyapi -config /var/lib/cliproxyapi/config.yaml -claude-login -no-browser`
          (`-codex-login` for Codex, `-xai-login` for xAI).
        '';
        duration = "0s";
        from = 3600;
        noData = "OK";
      };
    }
  ];

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.litellm = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.keycloak
          config.flake.modules.terranix.random
          {
            terraform.backend.s3.key = "services/litellm.tfstate";
            dns.litellm = {
              name = "litellm";
              tunnel = "scottylabs-infra-01";
              comment = "LiteLLM AI gateway fronting cli-proxy-api";
            };
            resource.keycloak_openid_client.litellm = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "litellm";
              name = "LiteLLM";
              enabled = true;
              access_type = "CONFIDENTIAL";
              standard_flow_enabled = true;
              direct_access_grants_enabled = false;
              valid_redirect_uris = [ "https://litellm.scottylabs.org/sso/callback" ];
            };

            resource.keycloak_openid_group_membership_protocol_mapper.litellm_groups = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "\${keycloak_openid_client.litellm.id}";
              name = "groups";
              claim_name = "groups";
              full_path = true;
            };

            resource.random_password = {
              litellm_master_key = {
                length = 48;
                special = false;
              };
              litellm_salt_key = {
                length = 48;
                special = false;
              };
              cli_proxy_api_key = {
                length = 48;
                special = false;
              };
            };

            resource.vault_kv_secret_v2 = {
              litellm_oidc = {
                mount = "secret";
                name = "infra/litellm-oidc";
                data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.litellm.client_secret })}";
              };
              litellm_master_key = {
                mount = "secret";
                name = "infra/litellm-master-key";
                data_json = ''''${jsonencode({ MASTER_KEY = "sk-''${random_password.litellm_master_key.result}" })}'';
              };
              litellm_salt_key = {
                mount = "secret";
                name = "infra/litellm-salt-key";
                data_json = "\${jsonencode({ SALT_KEY = random_password.litellm_salt_key.result })}";
              };
              cli_proxy_api_key = {
                mount = "secret";
                name = "infra/cli-proxy-api-key";
                data_json = "\${jsonencode({ API_KEY = random_password.cli_proxy_api_key.result })}";
              };
            };
          }
        ];
      };
    };
}
