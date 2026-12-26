{
  config,
  grafana,
  ...
}:
let
  inherit (config.dns) zones;
  inherit (config.flake.dns.org.scottylabs) kennel secrets;
in
{
  flake.dns.org.scottylabs.kennel = {
    HOST = "scottylabs-deploy-01";
    STATE = "kennel";
    COMMENT = "Kennel deployment platform";
    PROBE.path = "/metrics";
    METRICS.kennel.scheme = "https";
    SECRETS = {
      kennel = {
        owner = "kennel";
        group = "kennel";
        mode = "0440";
        restartUnits = [ "kennel.service" ];
      };
      kennel-webhook-secret = {
        owner = "kennel";
        group = "kennel";
        restartUnits = [ "kennel.service" ];
      };
      kennel-forgejo-token = {
        owner = "kennel";
        group = "kennel";
        restartUnits = [ "kennel.service" ];
      };
    };
  };

  flake.dns.net.scottylabs."*" = {
    HOST = "scottylabs-deploy-01";
    STATE = "kennel";
    COMMENT = "Kennel deployment platform wildcard";
  };

  flake.modules.nixos.scottylabs-deploy-01 =
    {
      config,
      host,
      inputs,
      ...
    }:

    {
      imports = [
        inputs.kennel.nixosModules.default
      ];

      scottylabs.backup = {
        sqlite.kennel = "/var/lib/kennel/kennel.db";
        valkey.kennel = "/var/lib/private/kennel-valkey";
      };

      services.kennel = {
        enable = true;
        package = inputs.kennel.packages.x86_64-linux.kennel;
        nixPackage = config.nix.package;
        webhookSecretFile = config.sops.secrets.kennel-webhook-secret.path;
        nixbotTokenFile = "/run/credentials/kennel.service/nixbot-token";
        environmentFile = config.sops.secrets.kennel.path;
        api.port = 3001;

        # Published for ricochet's return_to allowlist (services.ricochet.allowedHostsFile)
        customDomainsFile = "/run/kennel/custom-domains";

        domains = {
          ephemeral = "scottylabs.net";
          cloudflare = {
            tunnelId = host.TUNNEL.id;
            inherit zones;
          };
        };

        resources.postgres.enable = true;
        resources.valkey.enable = true;

        resources.garage = {
          enable = true;
          # Public S3 endpoint clients presign against
          s3Endpoint = "https://${kennel.s3.FQDN}";
        };

        secrets = {
          enable = true;
          vaultEndpoint = "openbao://${secrets.FQDN}/secret?auth=approle";
        };

        forgejo.apiTokenFile = config.sops.secrets.kennel-forgejo-token.path;
      };

      systemd.services.kennel.vault = {
        # nixbot sends this token to /nixbot, see infra-01/nixbot.nix
        infraSecrets.nixbot-token = {
          path = "kennel-nixbot";
          key = "TOKEN";
        };

        environmentTemplate = ''
          {{ with secret "secret/data/infra/cloudflare-kennel" }}CLOUDFLARE_API_TOKEN={{ .Data.data.TOKEN }}{{ end }}
        '';
      };

      scottylabs.postgresql.databases = [ "kennel" ];

      services.postgresql.ensureUsers = [
        {
          name = "kennel";
          ensureClauses = {
            createdb = true;
            createrole = true;
          };
        }
      ];
    };

  scottylabs.observability = {
    dashboards = [
      {
        folder = "kennel";
        name = "overview";
        source = grafana.dashboard {
          title = "Kennel";
          uid = "kennel-overview";
          tags = [ "kennel" ];
          from = "now-6h";
          panels = [
            (grafana.stat {
              title = "Projects";
              id = 1;
              pos = {
                h = 5;
                w = 4;
                x = 0;
                y = 0;
              };
              targets = [ (grafana.target { expr = "kennel_projects"; }) ];
              defaults = {
                unit = "short";
              };
              options = {
                graphMode = "none";
                colorMode = "value";
                reduceOptions.calcs = [ "lastNotNull" ];
              };
            })
            (grafana.stat {
              title = "Deployments";
              id = 2;
              pos = {
                h = 5;
                w = 4;
                x = 4;
                y = 0;
              };
              targets = [ (grafana.target { expr = "kennel_deployments"; }) ];
              defaults = {
                unit = "short";
                color = {
                  mode = "fixed";
                  fixedColor = "green";
                };
              };
              options = {
                graphMode = "none";
                colorMode = "value";
                reduceOptions.calcs = [ "lastNotNull" ];
              };
            })
            (grafana.stat {
              title = "Failed deployments";
              id = 3;
              pos = {
                h = 5;
                w = 4;
                x = 8;
                y = 0;
              };
              targets = [
                (grafana.target {
                  expr = "count(node_systemd_unit_state{name=~\"kennel-.*\\\\.service\",state=\"failed\"} == 1) or vector(0)";
                })
              ];
              defaults = {
                unit = "short";
                thresholds = {
                  mode = "absolute";
                  steps = [
                    {
                      color = "green";
                      value = null;
                    }
                    {
                      color = "red";
                      value = 1;
                    }
                  ];
                };
              };
              options = {
                graphMode = "none";
                colorMode = "value";
                reduceOptions.calcs = [ "lastNotNull" ];
              };
            })
            (grafana.timeseries {
              title = "Deploy requests over time";
              id = 4;
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 0;
              };
              targets = [
                (grafana.target {
                  expr = "kennel_deploy_requests";
                  legend = "{{status}}";
                })
              ];
              defaults = {
                unit = "short";
                custom.stacking.mode = "normal";
              };
            })
            (grafana.timeseries {
              title = "Waiting for artifacts and failed by stage";
              id = 5;
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 5;
              };
              targets = [
                (grafana.target {
                  expr = "kennel_deploy_requests{status=\"pending\"}";
                  legend = "pending";
                })
                (grafana.target {
                  expr = "kennel_deploy_failures";
                  legend = "failed: {{stage}}";
                })
              ];
              defaults = {
                unit = "short";
              };
            })
            (grafana.table {
              title = "Most recently started deployments (top 20)";
              id = 6;
              pos = {
                h = 12;
                w = 12;
                x = 0;
                y = 13;
              };
              targets = [
                (grafana.target {
                  expr = "topk(20, node_systemd_unit_start_time_seconds{name=~\"kennel-.*\\\\.service\"})";
                  format = "table";
                  instant = true;
                })
              ];
              transformations = [
                {
                  id = "organize";
                  options.excludeByName = {
                    "__name__" = true;
                    "Time" = true;
                    "job" = true;
                    "state" = true;
                  };
                }
                {
                  id = "convertFieldType";
                  options.conversions = [
                    {
                      destinationType = "time";
                      targetField = "Value";
                    }
                  ];
                }
                {
                  id = "renameByRegex";
                  options = {
                    regex = "Value";
                    renamePattern = "Started";
                  };
                }
              ];
            })
            (grafana.timeseries {
              title = "Restart count (top 10 kennel units)";
              id = 7;
              pos = {
                h = 12;
                w = 12;
                x = 12;
                y = 8;
              };
              targets = [
                (grafana.target {
                  expr = "topk(10, node_systemd_service_restart_total{name=~\"kennel-.*\\\\.service\"})";
                  legend = "{{name}}";
                })
              ];
              defaults = {
                unit = "short";
              };
            })
            (grafana.table {
              title = "Currently failed kennel units";
              id = 8;
              pos = {
                h = 8;
                w = 24;
                x = 0;
                y = 25;
              };
              targets = [
                (grafana.target {
                  expr = "node_systemd_unit_state{name=~\"kennel-.*\\\\.service\",state=\"failed\"} == 1";
                  format = "table";
                  instant = true;
                })
              ];
              transformations = [
                {
                  id = "organize";
                  options.excludeByName = {
                    "__name__" = true;
                    "Time" = true;
                    "Value" = true;
                    "state" = true;
                    "job" = true;
                  };
                }
              ];
            })
            (grafana.timeseries {
              title = "CPU usage per deployment";
              id = 10;
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 33;
              };
              targets = [
                (grafana.target {
                  expr = "label_replace(rate(container_cpu_usage_seconds_total{id=~\"/kennel\\\\.slice/kennel-.*\\\\.service\",cpu=\"total\"}[5m]), \"unit\", \"$1\", \"id\", \"/kennel\\\\.slice/(.+)\\\\.service\")";
                  legend = "{{unit}}";
                })
              ];
              defaults = {
                unit = "percentunit";
                custom = {
                  stacking.mode = "normal";
                  fillOpacity = 30;
                };
              };
            })
            (grafana.timeseries {
              title = "Memory working set per deployment";
              id = 11;
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 33;
              };
              targets = [
                (grafana.target {
                  expr = "label_replace(container_memory_working_set_bytes{id=~\"/kennel\\\\.slice/kennel-.*\\\\.service\"}, \"unit\", \"$1\", \"id\", \"/kennel\\\\.slice/(.+)\\\\.service\")";
                  legend = "{{unit}}";
                })
              ];
              defaults = {
                unit = "bytes";
              };
            })
            (grafana.timeseries {
              title = "Tasks per deployment";
              id = 9;
              pos = {
                h = 8;
                w = 24;
                x = 0;
                y = 41;
              };
              targets = [
                (grafana.target {
                  expr = "node_systemd_unit_tasks_current{name=~\"kennel-.*\\\\.service\"}";
                  legend = "{{name}}";
                })
              ];
              defaults = {
                unit = "short";
              };
            })
          ];
        };
      }
    ];
    alerts.rules = [
      {
        name = "kennel-deploy-failed";
        source = grafana.promAlert {
          name = "kennel";
          uid = "infra-kennel-deploy-failed";
          title = "Kennel deployment failed";
          expr = "node_systemd_unit_state{name=~\"kennel-.*\\\\.service\",state=\"failed\"} == bool 1";
          severity = "critical";
          summary = "{{ $labels.name }} on {{ $labels.instance }} is in failed state";
          duration = "5m";
        };
      }
      {
        name = "kennel-deploy-platform-failure";
        source = grafana.promAlert {
          name = "kennel";
          uid = "infra-kennel-deploy-platform-failure";
          title = "Kennel deploy failed in the platform";
          expr = "kennel_deploy_failures{stage=~\"provision|systemd|routing|internal\"} > bool 0";
          severity = "critical";
          summary = "A kennel deploy failed at the {{ $labels.stage }} stage; search kennel.service logs for \"deploy failed\"";
        };
      }
    ];
  };

  tofu.kennel = {
    managedPaths = [
      "auth/approle/role/kennel"
      "auth/approle/role/kennel/*"
      "sys/policies/acl/kennel"
    ];

    resource.vault_policy.kennel = {
      name = "kennel";
      policy = ''
        path "secret/data/secretspec/+/+/*" {
          capabilities = ["read"]
        }

        path "secret/metadata/secretspec/+/+/*" {
          capabilities = ["list", "read"]
        }

        # Project specs reach shared cache credentials by ref
        path "secret/data/shared/*" {
          capabilities = ["read"]
        }

        path "secret/metadata/shared/*" {
          capabilities = ["list", "read"]
        }
      '';
    };

    resource.vault_approle_auth_backend_role.kennel = {
      backend = "approle";
      role_name = "kennel";
      token_policies = [ "\${vault_policy.kennel.name}" ];
      token_ttl = 3600;
      token_max_ttl = 86400;
      secret_id_ttl = 0;
    };

    output.kennel_approle_role_id.value = "\${vault_approle_auth_backend_role.kennel.role_id}";
  };
}
