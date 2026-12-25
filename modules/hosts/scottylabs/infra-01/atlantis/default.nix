{
  config,
  grafana,
  inputs,
  lib,
  ...
}:
let
  # ScottyLabs repos atlantis plans and applies
  repos = [
    "infrastructure"
    "governance"
  ];
in
{
  flake.modules.nixos.scottylabs-infra-01-atlantis =
    { config, pkgs, ... }:
    let
      forgejoProvider = pkgs.stdenvNoCC.mkDerivation {
        pname = "terraform-provider-forgejo";
        version = "1.7.0-team-repository-and-topics";
        src = pkgs.fetchurl {
          url = "https://github.com/ap-1/terraform-provider-forgejo/releases/download/v1.7.0-team-repository-and-topics/terraform-provider-forgejo_1.7.0-team-repository-and-topics_linux_amd64.zip";
          hash = "sha256-2cSyXkfnfWA7QiGR0vqGyjfDAeGJ4ulqnUKbA4oKpn4=";
        };
        nativeBuildInputs = [ pkgs.unzip ];
        sourceRoot = ".";
        dontConfigure = true;
        dontBuild = true;
        installPhase = ''
          runHook preInstall
          install -Dm755 -t "$out" terraform-provider-forgejo_*
          runHook postInstall
        '';
      };

      # Patched svalabs/forgejo fork, substituted at plan/apply via dev_overrides
      forgejoTfrc = pkgs.writeText "forgejo-dev-overrides.tfrc" ''
        provider_installation {
          dev_overrides {
            "svalabs/forgejo" = "${forgejoProvider}"
          }
          direct {}
        }
      '';

      plugins = import ./_providers.nix { inherit inputs pkgs forgejoProvider; };

      cmuvpn = pkgs.callPackage "${inputs.cmuvpn}/nix/package.nix" { };

      googlegroupsSession = pkgs.writeShellApplication {
        name = "googlegroups-session";
        runtimeInputs = [ cmuvpn ];
        text = ''
          cmuvpn-cookies https://www.google.com/a/andrew.cmu.edu/ServiceLogin < ${config.sops.secrets.googlegroups.path}
        '';
      };

      # Keyless login for governance's googleplay provider
      governanceGoogleCredentials = pkgs.writeText "governance-google-credentials.json" (
        builtins.toJSON {
          type = "external_account";
          audience = "//iam.googleapis.com/projects/58219468824/locations/global/workloadIdentityPools/governance/providers/openbao";
          subject_token_type = "urn:ietf:params:oauth:token-type:jwt";
          token_url = "https://sts.googleapis.com/v1/token";
          service_account_impersonation_url = "https://iamcredentials.googleapis.com/v1/projects/-/serviceAccounts/governance@scottylabs-play-console.iam.gserviceaccount.com:generateAccessToken";
          credential_source.executable = {
            command = "${
              lib.getExe inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.openbao-google-token
            } governance-play";
            timeout_millis = 10000;
          };
        }
      );

      domain = "atlantis.scottylabs.org";
    in
    {
      services.atlantis = {
        enable = true;
        # TODO: https://github.com/runatlantis/atlantis/pull/6715
        package = pkgs.atlantis.overrideAttrs (old: {
          patches = (old.patches or [ ]) ++ [ ./comment-namespace.patch ];
        });
        environmentFile = config.sops.secrets.atlantis.path;
        extraPackages = [
          (pkgs.writeShellApplication {
            name = "configure-atlantis-autoplan";
            runtimeInputs = [
              config.nix.package
              pkgs.coreutils
              pkgs.jq
            ];
            text = builtins.readFile ./configure-atlantis-autoplan.sh;
          })
          pkgs.opentofu
          (pkgs.writeShellApplication {
            name = "tofu-init";
            runtimeInputs = [
              pkgs.opentofu
              pkgs.coreutils
              pkgs.jq
            ];
            text = builtins.readFile ./tofu-init.sh;
          })
          config.nix.package
          pkgs.go
          pkgs.unzip
          googlegroupsSession
          pkgs.curl
        ];
        settings = {
          atlantis-url = "https://${domain}";
          # atlantis defaults to ~/.atlantis
          data-dir = config.services.atlantis.dataDir;
          gitea-base-url = "https://git.cmu.dev";
          gitea-user = "scottylabs-bot";
          repo-allowlist = lib.concatMapStringsSep "," (repo: "git.cmu.dev/ScottyLabs/${repo}") repos;
          # Plans run code from the PR with atlantis's credentials
          allow-fork-prs = false;
          default-tf-distribution = "opentofu";
          write-git-creds = true;
          allow-commands = "all";
          hide-prev-plan-comments = true;
          hide-unchanged-plan-comments = true;
          enable-diff-markdown-format = true;
          fail-on-pre-workflow-hook-error = true;
          repo-config = "${./repo-config.yml}";
        };
        environment = {
          TF_PLUGIN_CACHE_DIR = "/var/lib/atlantis/plugin-cache";
          TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE = "1";
          FORGEJO_TFRC = "${forgejoTfrc}";
          TERRANIX_PLUGIN_DIR = "/var/lib/atlantis/providers/terranix";
          GOVERNANCE_PLUGIN_DIR = "/var/lib/atlantis/providers/governance";
          GOVERNANCE_GOOGLE_CREDENTIALS = "${governanceGoogleCredentials}";
          # governance requires atlantis/plan on these repos' default branch
          TF_VAR_atlantis_repos = builtins.toJSON repos;
          # private flake inputs are fetched over SSH
          GIT_SSH_COMMAND = "${lib.getExe pkgs.openssh} -i /run/credentials/atlantis.service/vendor-ssh-key";
          # Lets Google providers run the OpenBao token script
          GOOGLE_EXTERNAL_ACCOUNT_ALLOW_EXECUTABLES = "1";
        };
      };

      services.caddy = {
        enable = true;
        virtualHosts.${domain}.extraConfig = ''
          reverse_proxy localhost:${toString config.services.atlantis.settings.port}
        '';
      };

      scottylabs.caddy.sso.sites.atlantis = {
        inherit domain;
        # Forgejo webhooks carry their own secret
        publicPaths = [ "/events" ];
      };

      sops.secrets.atlantis = {
        restartUnits = [ "atlantis.service" ];
        owner = "atlantis";
        mode = "0400";
      };

      sops.secrets.googlegroups = {
        owner = "atlantis";
        mode = "0400";
      };

      # atlantis exits at startup if the gitea API is down
      systemd.services.atlantis = {
        after = [
          "network-online.target"
          "forgejo.service"
          "caddy.service"
        ];
        wants = [
          "network-online.target"
          "caddy.service"
        ];
        serviceConfig.ExecStartPre = "${pkgs.curl}/bin/curl --fail --silent --output /dev/null --retry 60 --retry-delay 1 --retry-all-errors https://git.cmu.dev/api/v1/version";
        # Paused: never true, so deploys and reboots skip starting it.
        # services.atlantis.enable = false would remove the user that owns its secrets.
        unitConfig.ConditionPathExists = "!/";
      };

      systemd.services.atlantis.serviceConfig.EnvironmentFile = [
        config.sops.secrets.tofu-providers.path
      ];

      # Fixed paths for tofu's plugin cache to link into
      systemd.services.atlantis.serviceConfig.BindReadOnlyPaths = [
        "${plugins.terranix}:/var/lib/atlantis/providers/terranix"
        "${plugins.governance}:/var/lib/atlantis/providers/governance"
      ];

      systemd.services.atlantis.vault.environmentTemplate = ''
        {{ with secret "secret/data/infra/atlantis" }}ATLANTIS_GITEA_WEBHOOK_SECRET={{ .Data.data.GITEA_WEBHOOK_SECRET }}{{ end }}
        {{ with secret "secret/data/infra/nixbot-governance" }}NIXBOT_TOKEN={{ .Data.data.TOKEN }}{{ end }}
      '';

      systemd.services.atlantis.vault.infraSecrets.vendor-ssh-key = {
        path = "atlantis-vendor-ssh";
        key = "PRIVATE_KEY";
      };

      systemd.tmpfiles.rules = [ "d /var/lib/atlantis/plugin-cache 0755 atlantis atlantis -" ];
    };

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "atlantis";
      source = grafana.dashboard {
        title = "Atlantis";
        uid = "infra-atlantis";
        from = "now-24h";
        panels = [
          (grafana.stat {
            title = "Atlantis up";
            pos = {
              h = 4;
              w = 4;
              x = 0;
              y = 0;
            };
            id = 1;
            targets = [ (grafana.target { expr = "up{job=\"atlantis\"}"; }) ];
            defaults = {
              unit = "short";
              mappings = [
                {
                  type = "value";
                  options = {
                    "0" = {
                      text = "DOWN";
                      color = "red";
                    };
                    "1" = {
                      text = "UP";
                      color = "green";
                    };
                  };
                }
              ];
              thresholds = {
                mode = "absolute";
                steps = [
                  {
                    color = "red";
                    value = null;
                  }
                  {
                    color = "green";
                    value = 1;
                  }
                ];
              };
            };
          })
          (grafana.stat {
            title = "Plan success rate (24h)";
            pos = {
              h = 4;
              w = 5;
              x = 4;
              y = 0;
            };
            id = 2;
            targets = [
              (grafana.target {
                expr = "100 * sum(increase({__name__=~\"atlantis_cmd_(autoplan|comment_plan)_execution_success\"}[24h])) / clamp_min(sum(increase({__name__=~\"atlantis_cmd_(autoplan|comment_plan)_execution_(success|error|failure)\"}[24h])), 1)";
              })
            ];
            defaults = {
              unit = "percent";
              min = 0;
              max = 100;
              thresholds = {
                mode = "absolute";
                steps = [
                  {
                    color = "red";
                    value = null;
                  }
                  {
                    color = "yellow";
                    value = 80;
                  }
                  {
                    color = "green";
                    value = 95;
                  }
                ];
              };
            };
          })
          (grafana.stat {
            title = "Apply success rate (24h)";
            pos = {
              h = 4;
              w = 5;
              x = 9;
              y = 0;
            };
            id = 3;
            targets = [
              (grafana.target {
                expr = "100 * sum(increase(atlantis_cmd_comment_apply_execution_success[24h])) / clamp_min(sum(increase({__name__=~\"atlantis_cmd_comment_apply_execution_(success|error|failure)\"}[24h])), 1)";
              })
            ];
            defaults = {
              unit = "percent";
              min = 0;
              max = 100;
              thresholds = {
                mode = "absolute";
                steps = [
                  {
                    color = "red";
                    value = null;
                  }
                  {
                    color = "yellow";
                    value = 80;
                  }
                  {
                    color = "green";
                    value = 95;
                  }
                ];
              };
            };
          })
          (grafana.stat {
            title = "Apply errors (24h)";
            pos = {
              h = 4;
              w = 5;
              x = 14;
              y = 0;
            };
            id = 4;
            targets = [
              (grafana.target {
                expr = "sum(increase({__name__=~\"atlantis_cmd_comment_apply_execution_(error|failure)\"}[24h])) or vector(0)";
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
                    color = "yellow";
                    value = 1;
                  }
                  {
                    color = "red";
                    value = 5;
                  }
                ];
              };
            };
          })
          (grafana.stat {
            title = "Goroutines";
            pos = {
              h = 4;
              w = 5;
              x = 19;
              y = 0;
            };
            id = 5;
            targets = [
              (grafana.target { expr = "atlantis_scheduled_runtime_cpu_goroutines{job=\"atlantis\"}"; })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "Operations per minute (success)";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 4;
            };
            id = 10;
            targets = [
              (grafana.target {
                expr = "sum by (__name__) (rate({__name__=~\"atlantis_cmd_.*_execution_success\"}[5m])) * 60";
                legend = "{{__name__}}";
              })
            ];
            defaults = {
              unit = "ops/min";
              min = 0;
              custom = {
                stacking = {
                  mode = "normal";
                };
              };
            };
          })
          (grafana.timeseries {
            title = "Operations per minute (errors + failures)";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 4;
            };
            id = 11;
            targets = [
              (grafana.target {
                expr = "sum by (__name__) (rate({__name__=~\"atlantis_cmd_.*_execution_(error|failure)\"}[5m])) * 60";
                legend = "{{__name__}}";
              })
            ];
            defaults = {
              unit = "ops/min";
              min = 0;
            };
          })
          (grafana.timeseries {
            title = "Project execution latency (Tally summary, plan+apply unified)";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 12;
            };
            id = 20;
            targets = [
              (grafana.target {
                expr = "avg(atlantis_project_execution_time{quantile=\"0.5\"})";
                legend = "p50";
              })
              (grafana.target {
                expr = "avg(atlantis_project_execution_time{quantile=\"0.95\"})";
                legend = "p95";
              })
              (grafana.target {
                expr = "avg(atlantis_project_execution_time{quantile=\"0.99\"})";
                legend = "p99";
              })
            ];
            defaults = {
              unit = "s";
              min = 0;
            };
          })
          (grafana.timeseries {
            title = "Builder & pull-closed-cleanup throughput";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 12;
            };
            id = 21;
            targets = [
              (grafana.target {
                expr = "rate(atlantis_builder_execution_success[5m]) * 60";
                legend = "builder success/min";
              })
              (grafana.target {
                expr = "rate(atlantis_builder_execution_error[5m]) * 60";
                legend = "builder errors/min";
              })
              (grafana.target {
                expr = "rate(atlantis_pullclosed_cleanup_execution_success[5m]) * 60";
                legend = "pullclosed success/min";
              })
              (grafana.target {
                expr = "rate(atlantis_pullclosed_cleanup_execution_error[5m]) * 60";
                legend = "pullclosed errors/min";
              })
            ];
            defaults = {
              unit = "ops/min";
              min = 0;
            };
          })
          (grafana.table {
            title = "Project executions - success (24h)";
            pos = {
              h = 9;
              w = 12;
              x = 0;
              y = 20;
            };
            id = 30;
            targets = [
              (grafana.target {
                expr = "sum by (project, base_repo, workspace) (increase(atlantis_project_execution_success[24h]))";
                format = "table";
                instant = true;
              })
            ];
            transformations = [
              {
                id = "organize";
                options = {
                  excludeByName = {
                    Time = true;
                    __name__ = true;
                  };
                };
              }
            ];
          })
          (grafana.table {
            title = "Project executions - errors + failures (24h)";
            pos = {
              h = 9;
              w = 12;
              x = 12;
              y = 20;
            };
            id = 31;
            targets = [
              (grafana.target {
                expr = "sum by (project, base_repo, workspace) (increase({__name__=~\"atlantis_project_execution_(error|failure)\"}[24h]))";
                format = "table";
                instant = true;
              })
            ];
            transformations = [
              {
                id = "organize";
                options = {
                  excludeByName = {
                    Time = true;
                    __name__ = true;
                  };
                };
              }
            ];
          })
          (grafana.timeseries {
            title = "Goroutines & GC pauses";
            pos = {
              h = 7;
              w = 12;
              x = 0;
              y = 29;
            };
            id = 40;
            targets = [
              (grafana.target {
                expr = "atlantis_scheduled_runtime_cpu_goroutines{job=\"atlantis\"}";
                legend = "goroutines";
              })
              (grafana.target {
                expr = "rate(atlantis_scheduled_runtime_memory_gc_pause_total{job=\"atlantis\"}[5m])";
                legend = "gc pause ns/s";
              })
            ];
            defaults = {
              unit = "short";
              min = 0;
            };
          })
          (grafana.timeseries {
            title = "Process memory (Go runtime)";
            pos = {
              h = 7;
              w = 12;
              x = 12;
              y = 29;
            };
            id = 41;
            targets = [
              (grafana.target {
                expr = "atlantis_scheduled_runtime_memory_alloc{job=\"atlantis\"}";
                legend = "heap alloc";
              })
              (grafana.target {
                expr = "atlantis_scheduled_runtime_memory_heap_inuse{job=\"atlantis\"}";
                legend = "heap in-use";
              })
              (grafana.target {
                expr = "atlantis_scheduled_runtime_memory_sys{job=\"atlantis\"}";
                legend = "sys (reserved)";
              })
            ];
            defaults = {
              unit = "bytes";
              min = 0;
            };
          })
        ];
      };
    }
  ];

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.atlantis = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.keycloak
          config.flake.modules.terranix.random
          {
            terraform.backend.s3.key = "services/atlantis.tfstate";
            dns.atlantis = {
              name = "atlantis";
              tunnel = "scottylabs-infra-01";
              comment = "Atlantis OpenTofu PR automation";
            };

            terraform.required_providers.forgejo = {
              source = "svalabs/forgejo";
              version = "~> 1.0";
            };
            terraform.required_providers.tls.source = "hashicorp/tls";
            provider.forgejo = {
              host = "\${var.forgejo_url}";
              api_token = "\${var.forgejo_token}";
            };
            variable.forgejo_url = {
              type = "string";
              default = "https://git.cmu.dev";
            };
            variable.forgejo_token.sensitive = true;

            resource.random_password.atlantis_webhook_secret = {
              length = 64;
              special = false;
              # Change the date to generate a new secret
              keepers.rotated = "2026-12-25";
            };

            resource.vault_kv_secret_v2.atlantis_webhook = {
              mount = "secret";
              name = "infra/atlantis";
              data_json = "\${jsonencode({ GITEA_WEBHOOK_SECRET = random_password.atlantis_webhook_secret.result })}";
            };

            resource.keycloak_openid_client.atlantis = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "atlantis";
              name = "Atlantis";
              enabled = true;
              access_type = "CONFIDENTIAL";
              standard_flow_enabled = true;
              direct_access_grants_enabled = false;
              valid_redirect_uris = [
                "https://atlantis.scottylabs.org/auth/oauth2/scottylabs/authorization-code-callback"
              ];
            };

            resource.keycloak_openid_group_membership_protocol_mapper.atlantis_groups = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "\${keycloak_openid_client.atlantis.id}";
              name = "groups";
              claim_name = "groups";
              full_path = true;
            };

            resource.random_password.atlantis_jwt = {
              length = 64;
              special = false;
            };

            resource.vault_kv_secret_v2.atlantis_oidc = {
              mount = "secret";
              name = "infra/atlantis-oidc";
              data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.atlantis.client_secret })}";
            };

            resource.vault_kv_secret_v2.atlantis_jwt = {
              mount = "secret";
              name = "infra/atlantis-jwt";
              data_json = "\${jsonencode({ SECRET = random_password.atlantis_jwt.result })}";
            };

            data.forgejo_repository =
              lib.genAttrs repos (name: {
                owner = "ScottyLabs";
                inherit name;
              })
              // {
                vendor = {
                  owner = "ScottyLabs";
                  name = "infrastructure-vendor";
                };
              };

            resource.tls_private_key.atlantis_vendor.algorithm = "ED25519";

            resource.forgejo_deploy_key.atlantis_vendor = {
              repository_id = "\${data.forgejo_repository.vendor.id}";
              title = "atlantis";
              key = "\${trimspace(tls_private_key.atlantis_vendor.public_key_openssh)}";
              read_only = true;
            };

            resource.vault_kv_secret_v2.atlantis_vendor_ssh = {
              mount = "secret";
              name = "infra/atlantis-vendor-ssh";
              data_json = "\${jsonencode({ PRIVATE_KEY = tls_private_key.atlantis_vendor.private_key_openssh })}";
            };

            resource.forgejo_repository_webhook = lib.genAttrs repos (repo: {
              repository_id = "\${data.forgejo_repository.${repo}.id}";
              type = "forgejo";
              config = {
                url = "https://atlantis.scottylabs.org/events";
                content_type = "json";
                secret = "\${random_password.atlantis_webhook_secret.result}";
              };
              # Off while atlantis is paused, see ConditionPathExists
              active = false;
              events = [
                "pull_request"
                "pull_request_assign"
                "pull_request_label"
                "pull_request_milestone"
                "pull_request_comment"
                "pull_request_review_approved"
                "pull_request_review_rejected"
                "pull_request_review_comment"
                "pull_request_sync"
                "pull_request_review_request"
              ];
            });
          }
        ];
      };
    };
}
