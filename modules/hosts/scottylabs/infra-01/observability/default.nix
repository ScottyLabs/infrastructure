{ config, data, ... }:
{
  flake.modules.nixos.scottylabs-infra-01-observability =
    {
      config,
      inputs,
      lib,
      ...
    }:

    let
      hosts = builtins.attrValues inputs.self.nixosConfigurations;
      hostnames = map (host: host.config.networking.hostName) hosts;
      darwinHostnames = map (host: host.config.networking.hostName) (
        builtins.attrValues inputs.self.darwinConfigurations
      );

      nodeTargets = map (h: "${h}:${toString data.ports.nodeExporter}") (hostnames ++ darwinHostnames);
      systemdTargets = map (h: "${h}:${toString data.ports.systemdExporter}") hostnames;
      cadvisorTargets = map (h: "${h}:${toString data.ports.cadvisor}") hostnames;

      postgresTargets = map (
        host:
        "${host.config.networking.hostName}:${toString host.config.services.prometheus.exporters.postgres.port}"
      ) (lib.filter (host: host.config.services.postgresql.enable) hosts);
      forgejoTargets = map (
        host:
        "${host.config.networking.hostName}:${toString host.config.services.forgejo.settings.server.HTTP_PORT}"
      ) (lib.filter (host: host.config.services.forgejo.enable) hosts);
    in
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

      systemd.services.prometheus.vault.infraSecrets = {
        uptimekuma = {
          path = "uptime-kuma-metrics";
          key = "API_KEY";
        };
        litellmmetrics = {
          path = "litellm-master-key";
          key = "MASTER_KEY";
        };
      };

      sops.secrets = {
        bao-role-id.restartUnits = [ "vault-agent-files.service" ];
        bao-secret-id.restartUnits = [ "vault-agent-files.service" ];
      };

      services.vault.agents.files.settings = {
        vault.address = "https://secrets.scottylabs.org";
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

      scottylabs.prometheus = {
        enable = true;
        scrapeJobs = [
          {
            job_name = "prometheus";
            static_configs = [ { targets = [ "localhost:${toString data.ports.prometheus}" ]; } ];
          }
          {
            job_name = "node";
            static_configs = [ { targets = nodeTargets; } ];
          }
          {
            job_name = "systemd";
            static_configs = [ { targets = systemdTargets; } ];
          }
          {
            job_name = "loki";
            static_configs = [ { targets = [ "localhost:${toString data.ports.loki.http}" ]; } ];
            metrics_path = "/metrics";
          }
          {
            job_name = "tempo";
            static_configs = [ { targets = [ "localhost:${toString data.ports.tempo.http}" ]; } ];
          }
          {
            job_name = "grafana";
            static_configs = [ { targets = [ "localhost:${toString data.ports.grafana}" ]; } ];
          }
          {
            job_name = "otel-collector";
            static_configs = [ { targets = [ "localhost:${toString data.ports.otelCollector.metrics}" ]; } ];
          }
          {
            job_name = "postgres";
            static_configs = [ { targets = postgresTargets; } ];
          }
          {
            job_name = "caddy";
            static_configs = [ { targets = [ "localhost:${toString data.ports.caddyAdmin}" ]; } ];
          }
          {
            job_name = "openbao";
            static_configs = [ { targets = [ "localhost:${toString data.ports.openbao.api}" ]; } ];
            metrics_path = "/v1/sys/metrics";
            params.format = [ "prometheus" ];
          }
          {
            job_name = "garage";
            static_configs = [ { targets = [ "localhost:${toString data.ports.garage.admin}" ]; } ];
          }
          {
            job_name = "headscale";
            static_configs = [ { targets = [ "localhost:${toString data.ports.headscale.metrics}" ]; } ];
          }
          {
            job_name = "keycloak";
            static_configs = [ { targets = [ "localhost:${toString data.ports.keycloak.management}" ]; } ];
          }
          {
            job_name = "keycloak-events";
            static_configs = [ { targets = [ "localhost:${toString data.ports.keycloak.http}" ]; } ];
            metrics_path = "/realms/master/metrics";
          }
          {
            job_name = "forgejo";
            static_configs = [ { targets = forgejoTargets; } ];
            metrics_path = "/metrics";
          }
          {
            job_name = "kennel";
            scheme = "https";
            static_configs = [ { targets = [ "kennel.scottylabs.org" ]; } ];
          }
          {
            job_name = "cadvisor";
            static_configs = [ { targets = cadvisorTargets; } ];
          }
          {
            job_name = "uptime-kuma";
            static_configs = [ { targets = [ "localhost:${toString data.ports.uptimeKuma}" ]; } ];
            metrics_path = "/metrics";
            basic_auth = {
              username = "prometheus";
              password_file = "/run/credentials/prometheus.service/uptimekuma";
            };
          }
          {
            job_name = "litellm";
            static_configs = [ { targets = [ "localhost:${toString data.ports.litellm}" ]; } ];
            metrics_path = "/metrics/";
            authorization.credentials_file = "/run/credentials/prometheus.service/litellmmetrics";
          }
          {
            job_name = "atlantis";
            static_configs = [
              { targets = [ "localhost:${toString config.services.atlantis.settings.port}" ]; }
            ];
            metrics_path = "/metrics";
          }
          {
            job_name = "synapse";
            static_configs = [ { targets = [ "localhost:${toString data.ports.synapse.metrics}" ]; } ];
            metrics_path = "/_synapse/metrics";
          }
        ];
      };

      scottylabs.loki.enable = true;
      scottylabs.tempo.enable = true;
      scottylabs.grafana.enable = true;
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
                "instance"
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

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.observability = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.keycloak
          config.flake.modules.terranix.garage
          config.flake.modules.terranix.random
          {
            terraform.backend.s3.key = "services/observability.tfstate";
            dns = {
              grafana = {
                name = "grafana";
                tunnel = "scottylabs-infra-01";
                comment = "Grafana observability frontend";
              };
              uptime = {
                name = "uptime";
                tunnel = "scottylabs-infra-01";
                comment = "Uptime Kuma public status page";
              };
            };
            resource.keycloak_openid_client.grafana = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "grafana";
              name = "Grafana";
              enabled = true;
              access_type = "CONFIDENTIAL";
              standard_flow_enabled = true;
              direct_access_grants_enabled = false;
              valid_redirect_uris = [ "https://grafana.scottylabs.org/login/generic_oauth" ];
            };

            resource.keycloak_openid_group_membership_protocol_mapper.grafana_groups = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "\${keycloak_openid_client.grafana.id}";
              name = "groups";
              claim_name = "groups";
              full_path = true;
            };

            resource.random_password.grafana_secret_key = {
              length = 64;
              special = false;
            };

            resource.vault_kv_secret_v2 = {
              grafana_oidc = {
                mount = "secret";
                name = "infra/grafana-oidc";
                data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.grafana.client_secret })}";
              };
              grafana_secret_key = {
                mount = "secret";
                name = "infra/grafana-secret-key";
                data_json = "\${jsonencode({ SECRET_KEY = random_password.grafana_secret_key.result })}";
              };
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
          }
        ];
      };
    };
}
