{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) secrets;
in
{
  flake.dns.org.scottylabs.infra-01.SECRETS = {
    bao-role-id.restartUnits = [ "vault-agent-files.service" ];
    bao-secret-id.restartUnits = [ "vault-agent-files.service" ];
  };

  flake.modules.nixos.scottylabs-infra-01 =
    { config, ... }:

    {
      systemd.services.grafana.vault.infraSecrets = {
        oidc = {
          path = "grafana-oidc";
          key = "CLIENT_SECRET";
        };
        secretkey = {
          path = "grafana-secret-key";
          key = "SECRET_KEY";
        };
      };

      systemd.services.loki.vault.environmentTemplate = ''
        {{ with secret "secret/data/infra/loki-s3" }}{{ .Data.data.ENV }}{{ end }}
      '';

      systemd.services.tempo.vault.environmentTemplate = ''
        {{ with secret "secret/data/infra/tempo-s3" }}{{ .Data.data.ENV }}{{ end }}
      '';

      services.vault.agents.files.settings = {
        vault.address = "https://${secrets.FQDN}";
        auto_auth.method = [
          {
            type = "approle";
            config = {
              role_id_file_path = config.sops.secrets.bao-role-id.path;
              secret_id_file_path = config.sops.secrets.bao-secret-id.path;
              remove_secret_id_file_after_reading = false;
            };
          }
        ];
        template = [
          {
            contents = ''{{ with secret "secret/data/infra/discord-webhook-alerts" }}{{ .Data.data.URL }}{{ end }}'';
            destination = "/run/vault-files/discord-webhook-alerts";
            perms = "0400";
            user = "grafana";
          }
        ];
      };
    };

  scottylabs.observability.alerts = {
    contactPoints = [
      {
        name = "discord";
        source = {
          apiVersion = 1;
          contactPoints = [
            {
              orgId = 1;
              name = "discord";
              receivers = [
                {
                  uid = "discord-default";
                  type = "discord";
                  settings = {
                    url = "$__file{/run/vault-files/discord-webhook-alerts}";
                    use_discord_username = true;
                    use_embed_description = true;
                    message = ''
                      {{ range .Alerts }}{{ .Annotations.summary }}{{ if eq .Status "resolved" }} (resolved){{ end }}
                      {{ end }}'';
                  };
                }
              ];
            }
          ];
        };
      }
    ];
    policies = [
      {
        name = "default";
        source = {
          apiVersion = 1;
          policies = [
            {
              orgId = 1;
              receiver = "discord";
              group_by = [
                "alertname"
                "monitor_name"
              ];
              group_wait = "30s";
              group_interval = "5m";
              repeat_interval = "4h";
            }
          ];
        };
      }
    ];
  };

  tofu.observability = {
    imports = [ config.flake.modules.terranix.random ];

    resource.random_password.grafana_secret_key = {
      length = 64;
      special = false;
    };

    resource.vault_kv_secret_v2.grafana_secret_key = {
      mount = "secret";
      name = "infra/grafana-secret-key";
      data_json = "\${jsonencode({ SECRET_KEY = random_password.grafana_secret_key.result })}";
    };
  };

  tofu.garage = {
    resource.vault_kv_secret_v2 = {
      loki_s3 = {
        mount = "secret";
        name = "infra/loki-s3";
        data_json = ''''${jsonencode({ ENV = "LOKI_S3_ACCESS_KEY_ID=''${garage_key.loki.id}\nLOKI_S3_SECRET_ACCESS_KEY=''${garage_key.loki.secret_access_key}\n" })}'';
      };
      tempo_s3 = {
        mount = "secret";
        name = "infra/tempo-s3";
        data_json = ''''${jsonencode({ ENV = "TEMPO_S3_ACCESS_KEY=''${garage_key.tempo.id}\nTEMPO_S3_SECRET_KEY=''${garage_key.tempo.secret_access_key}\n" })}'';
      };
    };

    resource.garage_bucket = {
      loki_chunks.global_alias = "loki-chunks";
      tempo_traces.global_alias = "tempo-traces";
    };

    resource.garage_key = {
      loki.name = "loki";
      tempo.name = "tempo";
    };

    resource.garage_bucket_permission = {
      loki = {
        access_key_id = "\${garage_key.loki.id}";
        bucket_id = "\${garage_bucket.loki_chunks.id}";
        read = true;
        write = true;
        owner = false;
      };
      tempo = {
        access_key_id = "\${garage_key.tempo.id}";
        bucket_id = "\${garage_bucket.tempo_traces.id}";
        read = true;
        write = true;
        owner = false;
      };
    };
  };
}
