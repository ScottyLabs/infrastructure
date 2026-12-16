{ config, data, ... }:
{
  flake.modules.nixos.studentactivities-git-01-forgejo =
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
      forgejo = lib.getExe config.services.forgejo.package;
      tenant = "e36ee38f-91b8-4dca-9b13-caa5360c9714";
    in
    {
      disabledModules = [ "services/misc/forgejo.nix" ];
      imports = [ "${inputs.nixpkgs-forgejo-dump}/nixos/modules/services/misc/forgejo.nix" ];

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
          DEFAULT.APP_NAME = "CMU Git";

          server = {
            DOMAIN = "git.andrew.cmu.edu";
            ROOT_URL = "https://git.andrew.cmu.edu/";
            # Metrics for infra-01's Prometheus over the tailnet
            HTTP_ADDR = "0.0.0.0";
            HTTP_PORT = 3002;
            # git SSH over the host sshd on port 22
            SSH_PORT = 22;
            SSH_DOMAIN = "git.andrew.cmu.edu";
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
            SIGNING_NAME = "CMU Git";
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
            # Omit forks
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
            FROM = "CMU Git <noreply@cmu.dev>";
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
            # Andrew ID from the UPN
            USERNAME = "preferred_username";
          };

          openid = {
            ENABLE_OPENID_SIGNIN = false;
          };

          session.COOKIE_SECURE = true;

          # Only mldsa44-ed25519 keys, like the rest of sshd
          "ssh.minimum_key_sizes" = {
            ED25519 = -1;
            ED25519-SK = -1;
            ECDSA = -1;
            ECDSA-SK = -1;
            RSA = -1;
          };

          # blob storage on ScottyLabs' Garage over S3
          storage = {
            STORAGE_TYPE = "minio";
            MINIO_ENDPOINT = "s3.scottylabs.org";
            MINIO_USE_SSL = true;
            MINIO_BUCKET = "studentactivities-forgejo";
            MINIO_BUCKET_LOOKUP = "path";
            MINIO_LOCATION = "us-east-1";
          };

          # Organizations bring their own runners
          actions.ENABLED = true;
          # Queue bursts in Forgejo instead of exhausting the shared Postgres
          database.MAX_OPEN_CONNS = 50;
          metrics.ENABLED = true;
        };
      };

      # Instance signing key private half
      age.secrets.forgejo-signing-key = {
        file = ../../../../../secrets/studentactivities/git-01/forgejo-signing-key.age;
        path = signingKeyPriv;
        owner = "forgejo";
        group = "forgejo";
        mode = "0400";
        symlink = false;
      };

      age.secrets.forgejo-oidc.file = ../../../../../secrets/studentactivities/git-01/forgejo-oidc.age;

      systemd.tmpfiles.rules = [
        "d ${stateDir}/.ssh 0700 forgejo forgejo -"
        "L+ ${signingKeyPub} - - - - ${./signing.pub}"
        "d ${indexDir} 0750 forgejo forgejo -"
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

      scottylabs.backup.paths.git = {
        paths = [ config.services.forgejo.dump.backupDir ];
        timerConfig = null;
      };

      systemd.services.forgejo = {
        # Garage S3 creds and Cloudflare SMTP token from OpenBao
        vault.infraSecrets = {
          storage_access = {
            path = "studentactivities-forgejo-storage";
            key = "MINIO_ACCESS_KEY_ID";
          };
          storage_secret = {
            path = "studentactivities-forgejo-storage";
            key = "MINIO_SECRET_ACCESS_KEY";
          };
          smtp = {
            path = "cloudflare-smtp";
            key = "TOKEN";
          };
        };

        serviceConfig.LoadCredential = [ "oidc:${config.age.secrets.forgejo-oidc.path}" ];

        # ssh-keygen for SSH commit signing
        path = [ pkgs.openssh ];

        environment = {
          "FORGEJO__storage__MINIO_ACCESS_KEY_ID__FILE" = "/run/credentials/forgejo.service/storage_access";
          "FORGEJO__storage__MINIO_SECRET_ACCESS_KEY__FILE" =
            "/run/credentials/forgejo.service/storage_secret";
          "FORGEJO__mailer__PASSWD__FILE" = "/run/credentials/forgejo.service/smtp";
        };

        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];

        # TODO: add --admin-group once Apps:Forgejo:Admins syncs to Entra
        # Entra client secrets expire and get replaced in forgejo-oidc.age
        # Sync the CMU login source with it on each start
        preStart = lib.mkAfter ''
          args=(
            --name CMU
            --provider openidConnect
            --key dcb3fa9d-6dd9-4efc-afd8-712fc71ec57b
            --secret "$(cat "$CREDENTIALS_DIRECTORY/oidc")"
            --auto-discover-url https://login.microsoftonline.com/${tenant}/v2.0/.well-known/openid-configuration
            --scopes "openid email profile"
            --group-claim-name groups
            --allow-username-change
            --icon-url "https://identity.andrew.cmu.edu/incommon/cmu-181x125.gif"
            --skip-local-2fa
          )
          id=$(${forgejo} admin auth list | ${lib.getExe pkgs.gawk} '$2 == "CMU" { print $1 }')
          if [ -n "$id" ]; then
            ${forgejo} admin auth update-oauth --id "$id" "''${args[@]}"
          else
            ${forgejo} admin auth add-oauth "''${args[@]}"
          fi
        '';
      };

      services.caddy = {
        enable = true;
        virtualHosts."git.andrew.cmu.edu" = {
          anubis.upstream = "http://127.0.0.1:3002";
          extraConfig = ''
            @metrics path /metrics
            handle @metrics {
              respond 404
            }

            @actions path /api/actions/*
            handle @actions {
              reverse_proxy 127.0.0.1:3002
            }
          '';
        };
      };

      scottylabs.postgresql.databases = [ "forgejo" ];
    };

  # Backed up by infra-01
  flake.modules.nixos.scottylabs-infra-01-garage.scottylabs.backup.garage.studentactivities-forgejo.exclude =
    [
      "repo-archive/**"
      "actions_log/**"
    ];

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.studentactivities-forgejo = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.garage
          config.flake.modules.terranix.grouper
          {
            terraform.backend.s3.key = "services/studentactivities-forgejo.tfstate";

            # Grants site admin on git.andrew.cmu.edu through Entra's groups claim
            resource.grouper_group.admins.name = "Apps:Forgejo:Admins";

            resource.grouper_group_members.admins = {
              group = "\${grouper_group.admins.id}";
              subjects.ldap = [
                "apallati"
                "meribyte"
              ];
            };

            resource.garage_bucket.storage.global_alias = "studentactivities-forgejo";

            resource.garage_key.storage.name = "studentactivities-forgejo";

            resource.garage_bucket_permission.storage = {
              access_key_id = "\${garage_key.storage.id}";
              bucket_id = "\${garage_bucket.storage.id}";
              read = true;
              write = true;
              owner = false;
            };

            resource.vault_kv_secret_v2.storage = {
              mount = "secret";
              name = "infra/studentactivities-forgejo-storage";
              data_json = "\${jsonencode({ MINIO_ACCESS_KEY_ID = garage_key.storage.id, MINIO_SECRET_ACCESS_KEY = garage_key.storage.secret_access_key })}";
            };
          }
        ];
      };
    };
}
