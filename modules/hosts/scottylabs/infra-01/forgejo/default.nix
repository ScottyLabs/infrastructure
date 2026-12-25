{
  config,
  data,
  grafana,
  ...
}:
{
  flake.modules.nixos.scottylabs-infra-01-forgejo =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:

    let
      inherit (config.services.forgejo) stateDir;
      signingKeyPriv = "${stateDir}/.ssh/signing";
      signingKeyPub = "${signingKeyPriv}.pub";
      indexDir = "${stateDir}/data/indexers";
      signingPubKey = ./signing.pub;
      sshHostKey = "${stateDir}/ssh/host";
    in
    {
      disabledModules = [ "services/misc/forgejo.nix" ];
      imports = [
        inputs.catppuccin.nixosModules.catppuccin
        "${inputs.nixpkgs-forgejo-dump}/nixos/modules/services/misc/forgejo.nix"
      ];

      services.forgejo = {
        enable = true;
        package = pkgs.forgejo;
        lfs.enable = true;
        dump = {
          enable = true;
          interval = "*-*-* 04,16:31:00";
          # Not compressed, so restic can deduplicate and compress dumps itself
          type = "tar";
          age = data.retention.forgejoDumps.h;
          # Garage data has its own backup
          extraArgs = [
            "--skip-lfs-data"
            "--skip-attachment-data"
            "--skip-package-data"
          ];
        };

        database = {
          type = "postgres";
          createDatabase = false;
          socket = "/run/postgresql";
          name = "forgejo";
          user = "forgejo";
        };

        settings = {
          DEFAULT.APP_NAME = "cmu.dev";

          server = {
            DOMAIN = "git.cmu.dev";
            ROOT_URL = "https://git.cmu.dev/";
            # Metrics for Prometheus over the tailnet
            HTTP_ADDR = "0.0.0.0";
            HTTP_PORT = data.ports.forgejo.http;
            # Cloudflare Spectrum listens on 22 and forwards to SSH_LISTEN_PORT
            SSH_PORT = 22;
            # SSH can't go through git.cmu.dev's Cloudflare Tunnel hostname
            SSH_DOMAIN = "ssh.cmu.dev";
            START_SSH_SERVER = true;
            BUILTIN_SSH_SERVER_USER = "git";
            SSH_LISTEN_HOST = "127.0.0.1";
            SSH_LISTEN_PORT = data.ports.forgejo.ssh;
            SSH_SERVER_HOST_KEYS = sshHostKey;
            SSH_SERVER_USE_PROXY_PROTOCOL = true;
            # The Worker sends UNKNOWN if Cloudflare doesn't provide the client address
            PROXY_PROTOCOL_ACCEPT_UNKNOWN = true;
            # Git SSH only through the built-in server
            SSH_CREATE_AUTHORIZED_KEYS_FILE = false;
          };

          repository = {
            DEFAULT_BRANCH = "main";
            DEFAULT_PRIVATE = "public";
            DEFAULT_PUSH_CREATE_PRIVATE = false;
            ENABLE_PUSH_CREATE_USER = true;
            ENABLE_PUSH_CREATE_ORG = true;
            # Stop crawlers from filling Garage with archives
            DISABLE_DOWNLOAD_SOURCE_ARCHIVES = true;
          };

          # Instance-signed commits Forgejo generates
          "repository.signing" = {
            FORMAT = "ssh";
            SIGNING_KEY = signingKeyPub;
            SIGNING_NAME = "cmu.dev";
            SIGNING_EMAIL = "noreply@cmu.dev";
            INITIAL_COMMIT = "always";
            CRUD_ACTIONS = "always";
            WIKI = "always";
            MERGES = "always";
          };

          # Code search
          indexer = {
            REPO_INDEXER_ENABLED = true;
            REPO_INDEXER_TYPE = "bleve";
            REPO_INDEXER_PATH = "${indexDir}/repos.bleve";
            # Omit (mainly governance) forks
            REPO_INDEXER_REPO_TYPES = "sources,mirrors,templates";
            REPO_INDEXER_EXCLUDE = lib.concatStringsSep "," [
              "**.lock" # cargo, uv, deno, bun, nix flakes, devenv, yarn
              "**package-lock.json"
              "**pnpm-lock.yaml"
              "**pins.lock.json" # tack
            ];
          };

          mailer = {
            ENABLED = true;
            PROTOCOL = "smtps";
            SMTP_ADDR = "smtp.mx.cloudflare.net";
            SMTP_PORT = 465;
            USER = "api_token";
            FROM = "cmu.dev <noreply@cmu.dev>";
          };

          service = {
            DISABLE_REGISTRATION = false;
            SHOW_REGISTRATION_BUTTON = true;
            REGISTER_EMAIL_CONFIRM = true;
            ENABLE_NOTIFY_MAIL = true;
          };

          oauth2_client = {
            OPENID_CONNECT_SCOPES = "email profile";
            ENABLE_AUTO_REGISTRATION = true;
            ACCOUNT_LINKING = "auto";
            UPDATE_AVATAR = true;
          };

          openid = {
            ENABLE_OPENID_SIGNIN = false;
          };

          session.COOKIE_SECURE = true;

          # blob storage on Garage over S3
          storage = {
            STORAGE_TYPE = "minio";
            MINIO_ENDPOINT = "127.0.0.1:${toString data.ports.garage.s3}";
            MINIO_USE_SSL = false;
            MINIO_BUCKET = "forgejo";
            MINIO_BUCKET_LOOKUP = "path";
            MINIO_LOCATION = "us-east-1";
          };

          actions.ENABLED = true;
          # Queue bursts in Forgejo instead of exhausting the shared Postgres
          database.MAX_OPEN_CONNS = 50;
          metrics.ENABLED = true;
        };
      };

      # Verify ssh.cmu.dev for nixbot and atlantis
      programs.ssh.knownHosts."ssh.cmu.dev".publicKeyFile = ./ssh-host.pub;

      # Let git SSH from this host skip Cloudflare Spectrum
      programs.ssh.extraConfig = ''
        Host ssh.cmu.dev
          HostName 127.0.0.1
          Port ${toString data.ports.forgejo.sshLocal}
          HostKeyAlias ssh.cmu.dev
      '';

      # Go through haproxy since git's ssh client can't send PROXY headers
      services.haproxy = {
        enable = true;
        config = ''
          listen forgejo-ssh
            mode tcp
            bind 127.0.0.1:${toString data.ports.forgejo.sshLocal}
            timeout connect 5s
            timeout client 1h
            timeout server 1h
            server forgejo 127.0.0.1:${toString data.ports.forgejo.ssh} send-proxy
        '';
      };

      catppuccin = {
        enable = true;
        autoEnable = false;
        forgejo = {
          enable = true;
          flavor = "mocha";
          accent = "mauve";
        };
      };

      # Stock themes plus the two mauve catppuccin variants
      services.forgejo.settings.ui.THEMES = lib.mkForce (
        lib.concatStringsSep "," [
          "forgejo-auto"
          "forgejo-light"
          "forgejo-dark"
          "gitea-auto"
          "gitea-light"
          "gitea-dark"
          "forgejo-auto-deuteranopia-protanopia"
          "forgejo-light-deuteranopia-protanopia"
          "forgejo-dark-deuteranopia-protanopia"
          "forgejo-auto-tritanopia"
          "forgejo-light-tritanopia"
          "forgejo-dark-tritanopia"
          "catppuccin-mocha-mauve"
          "catppuccin-latte-mauve"
        ]
      );

      # Instance signing key private half
      sops.secrets.forgejo-signing-key = {
        path = signingKeyPriv;
        owner = "forgejo";
        group = "forgejo";
        mode = "0400";
      };

      sops.secrets.forgejo-ssh-host-key = {
        path = sshHostKey;
        owner = "forgejo";
        group = "forgejo";
        mode = "0400";
        restartUnits = [ "forgejo.service" ];
      };

      systemd.tmpfiles.rules = [
        "d ${stateDir}/.ssh 0700 forgejo forgejo -"
        "L+ ${signingKeyPub} - - - - ${signingPubKey}"
        "d ${stateDir}/ssh 0700 forgejo forgejo -"
        "d ${config.services.forgejo.customDir}/public/assets/img 0755 forgejo forgejo -"
        "L+ ${config.services.forgejo.customDir}/public/assets/img/logo.svg - - - - ${./logo.svg}"
        "L+ ${config.services.forgejo.customDir}/public/assets/img/favicon.svg - - - - ${./logo.svg}"
        "d ${indexDir} 0750 forgejo forgejo -"

        # Keep host sshd from accepting Forgejo users' keys
        "r ${stateDir}/.ssh/authorized_keys"
      ];

      # Keep out of btrbk snapshots
      disko.devices.disk.main.content.partitions.root.content.subvolumes = {
        "@forgejo-dump" = {
          mountpoint = config.services.forgejo.dump.backupDir;
          mountOptions = [
            "compress=zstd"
            "noatime"
          ];
        };
        "@forgejo-indexers" = {
          mountpoint = indexDir;
          mountOptions = [
            "compress=zstd"
            "noatime"
          ];
        };
      };

      # Start forgejo only once the index subvolume is mounted
      systemd.services.forgejo.unitConfig.RequiresMountsFor = [ indexDir ];

      systemd.services.forgejo-dump.onSuccess = [ "restic-backups-git.service" ];

      scottylabs.backup = {
        paths.git = {
          paths = [ config.services.forgejo.dump.backupDir ];
          timerConfig = null;
        };
        garage.forgejo.exclude = [
          "repo-archive/**"
          "actions_log/**"
        ];
      };

      # Keycloak OIDC client_secret from OpenBao
      systemd.services.forgejo = {
        vault.infraSecrets = {
          oidc = {
            path = "forgejo-oidc";
            key = "CLIENT_SECRET";
          };
          storage_access = {
            path = "forgejo-storage";
            key = "MINIO_ACCESS_KEY_ID";
          };
          storage_secret = {
            path = "forgejo-storage";
            key = "MINIO_SECRET_ACCESS_KEY";
          };
          smtp = {
            path = "cloudflare-smtp";
            key = "TOKEN";
          };
        };

        # ssh-keygen for SSH commit signing
        path = [ pkgs.openssh ];

        # Garage S3 creds and Cloudflare SMTP token from OpenBao
        environment = {
          "FORGEJO__storage__MINIO_ACCESS_KEY_ID__FILE" = "/run/credentials/forgejo.service/storage_access";
          "FORGEJO__storage__MINIO_SECRET_ACCESS_KEY__FILE" =
            "/run/credentials/forgejo.service/storage_secret";
          "FORGEJO__mailer__PASSWD__FILE" = "/run/credentials/forgejo.service/smtp";
        };

        wants = [
          "keycloak.service"
          "caddy.service"
          "network-online.target"
        ];
        after = [
          "keycloak.service"
          "caddy.service"
          "network-online.target"
        ];

        # Provision the CMU login source once
        preStart = lib.mkAfter ''
          if ! ${lib.getExe config.services.forgejo.package} admin auth list \
            | ${pkgs.gnugrep}/bin/grep -qw CMU; then
            ${lib.getExe config.services.forgejo.package} admin auth add-oauth \
              --name CMU \
              --provider openidConnect \
              --key forgejo \
              --secret "$(cat "$CREDENTIALS_DIRECTORY/oidc")" \
              --auto-discover-url https://idp.scottylabs.org/realms/scottylabs/.well-known/openid-configuration \
              --scopes "openid email profile" \
              --group-claim-name groups \
              --admin-group /projects/devops/admins \
              --allow-username-change \
              --icon-url "https://identity.andrew.cmu.edu/incommon/cmu-181x125.gif" \
              --skip-local-2fa
          fi
        '';
      };

      services.caddy.virtualHosts."git.cmu.dev" = {
        anubis.upstream = "http://127.0.0.1:${toString data.ports.forgejo.http}";
        extraConfig = ''
          @metrics path /metrics
          handle @metrics {
            respond 404
          }

          @actions path /api/actions/*
          handle @actions {
            reverse_proxy 127.0.0.1:${toString data.ports.forgejo.http}
          }
        '';
      };

      scottylabs.postgresql.databases = [ "forgejo" ];
    };

  scottylabs.observability = {
    dashboards = [
      {
        folder = "infra";
        name = "forgejo";
        source = grafana.dashboard {
          title = "Forgejo";
          uid = "infra-forgejo";
          panels = grafana.grid [
            (grafana.stat {
              title = "Up";
              pos = {
                w = 4;
                h = 5;
              };
              targets = [ (grafana.target { expr = "up{job=\"forgejo\"}"; }) ];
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
              title = "Repositories";
              pos = {
                w = 4;
                h = 5;
              };
              targets = [ (grafana.target { expr = "gitea_repositories"; }) ];
            })
            (grafana.stat {
              title = "Users";
              pos = {
                w = 4;
                h = 5;
              };
              targets = [ (grafana.target { expr = "gitea_users"; }) ];
            })
            (grafana.stat {
              title = "Organizations";
              pos = {
                w = 4;
                h = 5;
              };
              targets = [ (grafana.target { expr = "gitea_organizations"; }) ];
            })
            (grafana.stat {
              title = "Open issues";
              pos = {
                w = 4;
                h = 5;
              };
              targets = [ (grafana.target { expr = "gitea_issues_open"; }) ];
            })
            (grafana.stat {
              title = "Releases";
              pos = {
                w = 4;
                h = 5;
              };
              targets = [ (grafana.target { expr = "gitea_releases"; }) ];
            })
            (grafana.timeseries {
              title = "Issues";
              pos = {
                w = 12;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "gitea_issues_open";
                  legend = "open";
                })
                (grafana.target {
                  expr = "gitea_issues_closed";
                  legend = "closed";
                })
              ];
            })
            (grafana.timeseries {
              title = "Repositories & users";
              pos = {
                w = 12;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "gitea_repositories";
                  legend = "repositories";
                })
                (grafana.target {
                  expr = "gitea_users";
                  legend = "users";
                })
              ];
            })
            (grafana.timeseries {
              title = "Memory";
              pos = {
                w = 8;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "go_memstats_alloc_bytes{job=\"forgejo\"}";
                  legend = "alloc";
                })
                (grafana.target {
                  expr = "go_memstats_sys_bytes{job=\"forgejo\"}";
                  legend = "sys";
                })
              ];
              defaults.unit = "bytes";
            })
            (grafana.timeseries {
              title = "Goroutines";
              pos = {
                w = 8;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "go_goroutines{job=\"forgejo\"}";
                  legend = "goroutines";
                })
              ];
            })
            (grafana.timeseries {
              title = "CPU";
              pos = {
                w = 8;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "rate(process_cpu_seconds_total{job=\"forgejo\"}[5m])";
                  legend = "cpu";
                })
              ];
              defaults.unit = "percentunit";
            })
          ];
        };
      }
    ];
    alerts.rules = [
      {
        name = "forgejo-down";
        source = grafana.upAlert {
          name = "forgejo";
          job = "forgejo";
          uid = "infra-forgejo-down";
          title = "Forgejo down";
          severity = "critical";
          summary = "Forgejo on {{ $labels.instance }} is not responding to Prometheus scrapes";
          duration = "2m";
        };
      }
    ];
  };

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.forgejo = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.keycloak
          config.flake.modules.terranix.garage
          config.flake.modules.terranix.spectrum-proxy
          {
            terraform.backend.s3.key = "services/forgejo.tfstate";
            cloudflare.token = "terranix-forgejo";

            dns.git = {
              name = "git";
              zone = "cmu.dev";
              tunnel = "scottylabs-infra-01";
              comment = "Forgejo";
            };

            spectrumProxy.apps.forgejo-ssh = {
              zone = "cmu.dev";
              hostname = "ssh.cmu.dev";
              port = 22;
              target = "127.0.0.1:${toString data.ports.forgejo.ssh}";
            };

            resource.keycloak_openid_client.forgejo = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "forgejo";
              name = "cmu.dev";
              enabled = true;
              access_type = "CONFIDENTIAL";
              standard_flow_enabled = true;
              direct_access_grants_enabled = false;
              valid_redirect_uris = [ "https://git.cmu.dev/user/oauth2/CMU/callback" ];
            };

            resource.keycloak_openid_group_membership_protocol_mapper.forgejo_groups = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "\${keycloak_openid_client.forgejo.id}";
              name = "groups";
              claim_name = "groups";
              full_path = true;
            };

            resource.vault_kv_secret_v2.forgejo_oidc = {
              mount = "secret";
              name = "infra/forgejo-oidc";
              data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.forgejo.client_secret })}";
            };

            resource.garage_bucket.forgejo.global_alias = "forgejo";

            resource.garage_key.forgejo.name = "forgejo";

            resource.garage_bucket_permission.forgejo = {
              access_key_id = "\${garage_key.forgejo.id}";
              bucket_id = "\${garage_bucket.forgejo.id}";
              read = true;
              write = true;
              owner = false;
            };

            resource.vault_kv_secret_v2.forgejo_storage = {
              mount = "secret";
              name = "infra/forgejo-storage";
              data_json = "\${jsonencode({ MINIO_ACCESS_KEY_ID = garage_key.forgejo.id, MINIO_SECRET_ACCESS_KEY = garage_key.forgejo.secret_access_key })}";
            };

            resource.cloudflare_r2_bucket.forgejo_backups = {
              account_id = data.cloudflareAccount;
              name = "forgejo-backups";
            };
          }
        ];
      };
    };
}
