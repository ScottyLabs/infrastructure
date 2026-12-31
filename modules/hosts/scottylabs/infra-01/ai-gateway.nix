{ config, grafana, ... }:
{
  flake.dns.org.scottylabs.litellm.SECRETS.cli-proxy-api.restartUnits = [ "cliproxyapi.service" ];

  flake.modules.nixos.scottylabs-infra-01 =
    { config, ... }:

    let
      apiKeyFile = "/run/vault-files/cli-proxy-api-key";
    in
    {
      services.cliproxyapi = {
        enable = true;
        settings = {
          host = "127.0.0.1";
          port = 8317;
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
    };

  scottylabs.observability.alerts.rules = [
    {
      name = "cliproxyapi-refresh-token-rejected";
      source = grafana.thresholdAlert {
        name = "cliproxyapi";
        uid = "infra-cliproxyapi-refresh-token-rejected";
        title = "CLIProxyAPI refresh token rejected";
        datasource = grafana.lokiDs;
        # Claude token refreshes are at most 8h apart
        expr = ''
          sum(
            count_over_time({unit="cliproxyapi.service"} |= "invalid_grant" [9h])
            or absent_over_time({unit="cliproxyapi.service"} |= "auth file changed" |= "claude-" [9h])
          )
        '';
        threshold = 0;
        severity = "warning";
        summary = "cli-proxy-api on infra-01 had a refresh token rejected and needs a re-login";
        annotations.description = ''
          On infra-01, run `sudo -u cliproxyapi cliproxyapi -config /var/lib/cliproxyapi/config.yaml -claude-login -no-browser`
          (`-codex-login` for Codex, `-xai-login` for xAI).
        '';
        duration = "0s";
        from = 9 * 60 * 60;
        noData = "OK";
      };
    }
  ];

  tofu.litellm = {
    imports = [ config.flake.modules.terranix.random ];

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
  };
}
