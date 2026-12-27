{
  config,
  data,
  grafana,
  keycloak,
  ...
}:
let
  inherit (config.flake.dns.dev.cmu) git ssh;
  inherit (config.flake.dns.org.scottylabs) nixbot s3;
  grafanaDomain = config.flake.dns.org.scottylabs.grafana.FQDN;
  # haproxy adds the PROXY header for git on this host
  localSshPort = 2223;
in
{
  flake.dns.dev.cmu.git = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 3002;
      anubis = true;
    };
    STATE = "forgejo";
    COMMENT = "Forgejo";
    PROBE.path = "/api/healthz";
    METRICS.forgejo = { };
    OIDC = {
      id = "forgejo";
      name = "cmu.dev";
      redirects = [ "/user/oauth2/CMU/callback" ];
    };
    SECRETS.forgejo-signing-key = {
      path = "/var/lib/forgejo/.ssh/signing";
      owner = "forgejo";
      group = "forgejo";
    };
  };

  flake.dns.dev.cmu.ssh = {
    HOST = "scottylabs-infra-01";
    SPECTRUM = {
      worker = "forgejo-ssh";
      port = 22;
      target = 2222;
    };
    PROBE.banner = "^SSH-2[.]0-";
    STATE = "forgejo";
    SECRETS.forgejo-ssh-host-key = {
      path = "/var/lib/forgejo/ssh/host";
      owner = "forgejo";
      group = "forgejo";
      restartUnits = [ "forgejo.service" ];
    };
  };

  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:

    let
      inherit (config.services.forgejo) stateDir;
      signingKeyPub = "${config.sops.secrets.forgejo-signing-key.path}.pub";
      indexDir = "${stateDir}/data/indexers";
      signingPubKey = ./signing.pub;
      extraTabs = pkgs.writeText "extra_tabs.tmpl" ''
        {{if SliceUtils.Contains .Repository.Topics "nixbot"}}
          <a class="item" href="https://${nixbot.FQDN}/repos/gitea/{{.Repository.FullName}}" target="_blank" rel="noopener noreferrer">
            {{svg "nixos"}} Nixbot
          </a>
        {{end}}
        {{if SliceUtils.Contains .Repository.Topics "grafana"}}
          <a class="item" href="https://${grafanaDomain}/a/grafana-lokiexplore-app/explore/project/{{.Repository.Name}}/logs?patterns=%5B%5D&amp;var-ds=loki&amp;var-filters=project%7C%3D%7C{{.Repository.Name}}" target="_blank" rel="noopener noreferrer">
            {{svg "grafana"}} Grafana
          </a>
        {{end}}
      '';
      repoHeader = pkgs.runCommand "header.tmpl" { } ''
        patch -o $out ${config.services.forgejo.package.src}/templates/repo/header.tmpl ${./header.patch}
      '';
      templates = pkgs.linkFarm "forgejo-templates" {
        "custom/extra_tabs.tmpl" = extraTabs;
        "repo/header.tmpl" = repoHeader;
      };
    in
    {
      disabledModules = [ "services/misc/forgejo.nix" ];
      imports = [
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
          age = "12h";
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
            DOMAIN = git.FQDN;
            ROOT_URL = "https://${git.FQDN}/";
            # Metrics for Prometheus over the tailnet
            HTTP_ADDR = "0.0.0.0";
            HTTP_PORT = git.PROXY.port;
            # Cloudflare Spectrum listens on 22 and forwards to SSH_LISTEN_PORT
            SSH_PORT = 22;
            # SSH can't go through git.cmu.dev's Cloudflare Tunnel hostname
            SSH_DOMAIN = ssh.FQDN;
            START_SSH_SERVER = true;
            BUILTIN_SSH_SERVER_USER = "git";
            SSH_LISTEN_HOST = "127.0.0.1";
            SSH_LISTEN_PORT = ssh.SPECTRUM.target;
            SSH_SERVER_HOST_KEYS = config.sops.secrets.forgejo-ssh-host-key.path;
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
            DISABLED_REPO_UNITS = "repo.releases,repo.packages,repo.wiki";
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

          # Accounts only come from CMU logins
          service = {
            DISABLE_REGISTRATION = false;
            ALLOW_ONLY_EXTERNAL_REGISTRATION = true;
            SHOW_REGISTRATION_BUTTON = false;
            ENABLE_INTERNAL_SIGNIN = false;
            ENABLE_NOTIFY_MAIL = true;
          };

          oauth2_client = {
            OPENID_CONNECT_SCOPES = "email profile";
            ENABLE_AUTO_REGISTRATION = true;
          };

          openid = {
            ENABLE_OPENID_SIGNIN = false;
          };

          session.COOKIE_SECURE = true;

          # blob storage on Garage over S3
          storage = {
            STORAGE_TYPE = "minio";
            MINIO_ENDPOINT = s3.PROXY.address;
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
      programs.ssh.knownHosts.${ssh.FQDN}.publicKeyFile = ./ssh-host.pub;

      # Let git SSH from this host skip Cloudflare Spectrum
      programs.ssh.extraConfig = ''
        Host ${ssh.FQDN}
          HostName 127.0.0.1
          Port ${toString localSshPort}
          HostKeyAlias ${ssh.FQDN}
      '';

      # Go through haproxy since git's ssh client can't send PROXY headers
      services.haproxy = {
        enable = true;
        config = ''
          listen forgejo-ssh
            mode tcp
            bind 127.0.0.1:${toString localSshPort}
            timeout connect 5s
            timeout client 1h
            timeout server 1h
            server forgejo 127.0.0.1:${toString ssh.SPECTRUM.target} send-proxy
        '';
      };

      scottylabs.forgejo.public = {
        "assets/img/logo.svg" = ./logo.svg;
        "assets/img/favicon.svg" = ./logo.svg;
        "assets/img/svg/nixos.svg" = ./nixos.svg;
        "assets/img/svg/grafana.svg" = ./grafana.svg;
      };

      systemd.tmpfiles.rules = [
        "d ${stateDir}/.ssh 0700 forgejo forgejo -"
        "L+ ${signingKeyPub} - - - - ${signingPubKey}"
        "d ${stateDir}/ssh 0700 forgejo forgejo -"
        "L+ ${config.services.forgejo.customDir}/templates - - - - ${templates}"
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

      systemd.services.forgejo = {
        restartTriggers = [ templates ];
        # Start forgejo only once the index subvolume is mounted
        unitConfig.RequiresMountsFor = [ indexDir ];
      };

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
              --auto-discover-url ${keycloak.issuer}/.well-known/openid-configuration \
              --scopes "openid email profile" \
              --group-claim-name groups \
              --admin-group /projects/devops/admins \
              --allow-username-change \
              --icon-url "https://identity.andrew.cmu.edu/incommon/cmu-181x125.gif" \
              --skip-local-2fa
          fi
        '';
      };

      services.caddy.virtualHosts.${git.FQDN}.extraConfig = ''
        @metrics path /metrics
        handle @metrics {
          respond 404
        }

        @actions path /api/actions/*
        handle @actions {
          reverse_proxy ${git.PROXY.address}
        }
      '';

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

  tofu.garage = {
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
  };

  tofu.forgejo = {
    cloudflare.token = "terranix-forgejo";

    resource.cloudflare_r2_bucket.forgejo_backups = {
      account_id = data.cloudflareAccount;
      name = "forgejo-backups";
    };
  };
}
