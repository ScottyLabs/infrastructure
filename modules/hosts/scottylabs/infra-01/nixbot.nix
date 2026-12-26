{
  config,
  data,
  grafana,
  inputs,
  keycloak,
  lib,
  ...
}:
let
  inherit (config.flake.dns.dev.cmu) git ssh;
  inherit (config.flake.dns.org.scottylabs) kennel nixbot;
  cacheHost = config.dns.hosts.${config.flake.dns.org.scottylabs.cache.HOST};
in
{
  flake.dns.org.scottylabs.nixbot = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 8010;
      anubis = true;
    };
    STATE = "nixbot";
    COMMENT = "Nix CI";
    PROBE.path = "/health";
    OIDC.redirects = [ "/auth/oidc/callback" ];
    METRICS.nixbot = { };
    SECRETS = {
      cache-push.owner = "nixbot";
      cache-roots.owner = "nixbot";
      # SSH key for deploying hosts
      nixbot-effects.restartUnits = [ "nixbot.service" ];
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
      vendorSsh = "/run/nixbot/vendor-ssh";
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin" # goes to mac-01 and mac-02
      ];

      cache = "nixbot@${cacheHost.TAILNET}";
      knownHosts = pkgs.writeText "deploy-01-known-hosts" ''
        ${cacheHost.TAILNET} ${lib.fileContents cacheHost.SSH}
      '';
      sshOpts =
        key:
        "-i ${key} -o IdentitiesOnly=yes -o UserKnownHostsFile=${knownHosts} -o StrictHostKeyChecking=yes";
      nix = "${config.nix.package}/bin/nix";

      cacheRoots = pkgs.writeShellApplication {
        name = "nixbot-cache-roots";
        runtimeInputs = [
          pkgs.findutils
          pkgs.jq
          pkgs.openssh
        ];
        text = ''
          payload=$(cat)
          if [ "$(jq -r .pr_number <<<"$payload")" != "" ] \
            || [ "$(jq -r .branch <<<"$payload")" != "$(jq -r .default_branch <<<"$payload")" ]; then
            exit 0
          fi

          jq -r '.attributes[] | select(.drv_path != null) | .drv_path' <<<"$payload" |
            NIX_SSHOPTS="${sshOpts config.sops.secrets.cache-push.path}" \
              xargs -r ${nix} --extra-experimental-features nix-command copy --derivation --no-check-sigs \
              --to ssh-ng://${cache}

          ssh -T ${sshOpts config.sops.secrets.cache-roots.path} ${cache} <<<"$payload"
        '';
      };
    in
    {
      imports = [ inputs.nixbot.nixosModules.nixbot ];

      config = {
        services.nixbot = {
          enable = true;
          inherit (nixbot.PROXY) port;
          domain = nixbot.FQDN;
          nginx.enable = false;
          useHTTPS = true;

          # nixbot names OIDC users oidc:<issuer without https://>:<username>
          admins = map (name: "oidc:${lib.removePrefix "https://" keycloak.issuer}:${name}") (
            builtins.attrNames data.users
          );

          evalSystems = systems;
          buildSystems = systems;

          evalCommand = [
            (lib.getExe' inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default "iets")
            "eval-jobs"
            "--cache-dir"
            "/var/lib/nixbot/eval-cache"
          ];
          evalWritablePaths = [
            "/var/lib/nixbot/eval-cache"
            # ssh for private tack pins
            "/etc/ssh"
            vendorSsh
          ];
          evalConcurrency = 16;
          # nixbuild's maxJobs
          buildConcurrency = 100;

          gitea = {
            enable = true;
            instanceUrl = "https://${git.FQDN}";
            tokenFile = "/run/systemd-vaultd/sock";
            sshPrivateKeyFile = "/run/systemd-vaultd/sock";
            userAllowlist = [ "ScottyLabs" ];
            topic = null;
          };

          oidc = {
            enable = true;
            name = "ScottyLabs";
            discoveryUrl = "${keycloak.issuer}/.well-known/openid-configuration";
            clientId = "nixbot";
            clientSecretFile = "/run/systemd-vaultd/sock";
            # Match admins by Andrew ID instead of Keycloak's user UUID
            mapping.username = "preferred_username";
          };

          uploaders = [
            {
              name = "deploy-01";
              command = [
                nix
                "--extra-experimental-features"
                "nix-command"
                "copy"
                "--no-check-sigs"
                "--to"
                "ssh-ng://${cache}"
              ];
              environment.NIX_SSHOPTS = sshOpts config.sops.secrets.cache-push.path;
            }
          ];

          buildFinishedSteps = [
            {
              name = "deploy-01 roots";
              command = [ (lib.getExe cacheRoots) ];
            }
          ];

          effects.perRepoSecretFiles."gitea:ScottyLabs/infrastructure" =
            config.sops.secrets.nixbot-effects.path;

          # main and PRs are always built
          branches = {
            staging = {
              matchGlob = "staging";
              registerGCRoots = false;
            };
            dev = {
              matchGlob = "dev";
              registerGCRoots = false;
            };
          };

          # kennel deploys a branch once its manifest is in the binary cache
          postBuildSteps = [
            {
              name = "kennel";
              environment = { };
              # don't fail builds when kennel is down or doesn't deploy the repo
              warnOnly = true;
              onReuse = true;
              command = [
                (lib.getExe pkgs.curl)
                "--fail-with-body"
                "--silent"
                "--show-error"
                "--header"
                (inputs.nixbot.lib.interpolate "Authorization: Bearer %(secret:kennel-nixbot-token)s")
                "--data-urlencode"
                (inputs.nixbot.lib.interpolate "project=%(prop:project)s")
                "--data-urlencode"
                (inputs.nixbot.lib.interpolate "attr=%(prop:attr)s")
                "--data-urlencode"
                (inputs.nixbot.lib.interpolate "branch=%(prop:branch)s")
                "--data-urlencode"
                (inputs.nixbot.lib.interpolate "revision=%(prop:revision)s")
                "--data-urlencode"
                (inputs.nixbot.lib.interpolate "pr_number=%(prop:pr_number)s")
                "--data-urlencode"
                (inputs.nixbot.lib.interpolate "out_path=%(prop:out_path)s")
                "https://${kennel.FQDN}/nixbot"
              ];
            }
          ];
        };

        systemd.services.nixbot.vault.infraSecrets = {
          gitea-token = {
            path = "nixbot-forgejo";
            key = "TOKEN";
          };
          oidc-client-secret = {
            path = "nixbot-oidc";
            key = "CLIENT_SECRET";
          };
          kennel-nixbot-token = {
            path = "kennel-nixbot";
            key = "TOKEN";
          };
          gitea-ssh-key = {
            path = "nixbot-vendor-ssh";
            key = "PRIVATE_KEY";
          };
        };

        systemd.services.nixbot.preStart = ''
          install -d -m 0700 ${vendorSsh}
          rm -f ${vendorSsh}/id_ed25519
          install -m 0400 "$CREDENTIALS_DIRECTORY/gitea-ssh-key" ${vendorSsh}/id_ed25519
        '';

        # vendor key for nixbot's evaluators
        programs.ssh.extraConfig = ''
          Match originalhost ${ssh.FQDN} localuser nixbot
            IdentityFile ${vendorSsh}/id_ed25519
            IdentitiesOnly yes
        '';

        systemd.tmpfiles.rules = [
          # nixbot only writes its forge netrc at startup
          "x /tmp/systemd-private-%b-nixbot.service-*/tmp/forge-netrc-*"
          # iOS builds need Xcode in the store
          "L+ /nix/var/nix/gcroots/xcode-27.1 - - - - /nix/store/4zpbm301yk9iqhf96cxak2qy3ag14zj9-Xcode.app"
        ];

        services.caddy.virtualHosts.${nixbot.FQDN}.extraConfig = ''
          @machine path /webhooks/* /api/* /health
          handle @machine {
            reverse_proxy ${nixbot.PROXY.address}
          }
        '';
      };
    };

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "nixbot";
      source = grafana.dashboard {
        title = "nixbot";
        uid = "infra-nixbot";
        from = "now-6h";
        panels = grafana.grid [
          (grafana.stat {
            title = "Builds waiting or running";
            pos = {
              w = 6;
              h = 6;
            };
            targets = [ (grafana.target { expr = "nixbot_queue_depth"; }) ];
            defaults.unit = "short";
          })
          (grafana.stat {
            title = "Oldest unfinished build";
            pos = {
              w = 6;
              h = 6;
            };
            targets = [ (grafana.target { expr = "nixbot_builds_oldest_active_age_seconds"; }) ];
            defaults.unit = "s";
          })
          (grafana.stat {
            title = "Average build time";
            pos = {
              w = 6;
              h = 6;
            };
            targets = [
              (grafana.target {
                expr = "nixbot_build_duration_seconds_sum / nixbot_build_duration_seconds_count";
              })
            ];
            defaults.unit = "s";
          })
          (grafana.stat {
            title = "Average evaluation time";
            pos = {
              w = 6;
              h = 6;
            };
            targets = [
              (grafana.target { expr = "nixbot_eval_duration_seconds_sum / nixbot_eval_duration_seconds_count"; })
            ];
            defaults.unit = "s";
          })
          (grafana.timeseries {
            title = "Queue";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (kind, status) (nixbot_work_queue)";
                legend = "{{kind}} {{status}}";
              })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "Builds by status";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "nixbot_builds";
                legend = "{{status}}";
              })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "Waiting to upload to the cache";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum(nixbot_upload_queue_depth) or vector(0)";
                legend = "waiting";
              })
              (grafana.target {
                expr = "sum(nixbot_upload_queue_retrying) or vector(0)";
                legend = "retrying";
              })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "Effects by status";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (status) (nixbot_effects)";
                legend = "{{status}}";
              })
            ];
            defaults.unit = "short";
          })
        ];
      };
    }
  ];

  tofu.nixbot = {
    imports = [ config.flake.modules.terranix.random ];

    terraform.required_providers.forgejo = {
      source = "svalabs/forgejo";
      version = "~> 1.0";
    };
    terraform.required_providers.tls.source = "hashicorp/tls";
    provider.forgejo = [
      {
        host = "\${var.forgejo_url}";
        api_token = "\${var.forgejo_token}";
      }
      # Forgejo creates tokens only over basic auth
      {
        alias = "nixbot";
        host = "\${var.forgejo_url}";
        username = "\${forgejo_user.nixbot.login}";
        password = "\${random_password.nixbot_forgejo.result}";
      }
    ];
    variable.forgejo_url = {
      type = "string";
      default = "https://${git.FQDN}";
    };
    variable.forgejo_token.sensitive = true;

    resource.random_password.nixbot_forgejo = {
      length = 64;
      special = false;
    };

    resource.forgejo_user.nixbot = {
      login = "nixbot";
      full_name = "nixbot";
      email = "ops+nixbot@scottylabs.org";
      password = "\${random_password.nixbot_forgejo.result}";
      must_change_password = false;
    };

    resource.forgejo_personal_access_token.nixbot = {
      provider = "forgejo.nixbot";
      user = "\${forgejo_user.nixbot.login}";
      name = "nixbot";
      scopes = [
        "write:repository"
        "write:issue"
        "read:user"
      ];
    };

    # nixbot needs repo admin to manage its webhooks
    resource.forgejo_team.nixbot = {
      organization = "ScottyLabs";
      name = "nixbot";
      description = "nixbot CI";
      permission = "admin";
      includes_all_repositories = true;
      can_create_org_repo = false;
      units_map = lib.genAttrs [
        "repo.actions"
        "repo.code"
        "repo.ext_issues"
        "repo.ext_wiki"
        "repo.issues"
        "repo.packages"
        "repo.projects"
        "repo.pulls"
        "repo.releases"
        "repo.wiki"
      ] (_: "admin");
    };

    resource.forgejo_team_member.nixbot = {
      team_id = "\${forgejo_team.nixbot.id}";
      user = "\${forgejo_user.nixbot.login}";
    };

    resource.vault_kv_secret_v2.nixbot_forgejo = {
      mount = "secret";
      name = "infra/nixbot-forgejo";
      data_json = "\${jsonencode({ TOKEN = forgejo_personal_access_token.nixbot.token })}";
    };

    # private flake inputs are fetched over SSH
    resource.tls_private_key.nixbot_vendor.algorithm = "ED25519";

    data.forgejo_repository.vendor = {
      owner = "ScottyLabs";
      name = "infrastructure-vendor";
    };

    resource.forgejo_deploy_key.nixbot_vendor = {
      repository_id = "\${data.forgejo_repository.vendor.id}";
      title = "nixbot";
      key = "\${trimspace(tls_private_key.nixbot_vendor.public_key_openssh)}";
      read_only = true;
    };

    resource.vault_kv_secret_v2.nixbot_vendor_ssh = {
      mount = "secret";
      name = "infra/nixbot-vendor-ssh";
      data_json = "\${jsonencode({ PRIVATE_KEY = tls_private_key.nixbot_vendor.private_key_openssh })}";
    };

    # Shared with kennel on deploy-01, which checks it on /nixbot
    resource.random_password.kennel_nixbot = {
      length = 64;
      special = false;
    };

    resource.vault_kv_secret_v2.kennel_nixbot = {
      mount = "secret";
      name = "infra/kennel-nixbot";
      data_json = "\${jsonencode({ TOKEN = random_password.kennel_nixbot.result })}";
    };
  };
}
