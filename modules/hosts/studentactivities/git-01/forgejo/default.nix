{ config, ... }:
let
  inherit (config.flake.dns.edu.cmu.andrew) git;
  inherit (config.flake.dns.org.scottylabs) s3;
in
{
  flake.dns.edu.cmu.andrew.git = {
    HOST = "studentactivities-git-01";
    PROXY = {
      port = 3002;
      anubis = true;
    };
    PROBE.path = "/api/healthz";
    METRICS.forgejo = { };
    SECRETS = {
      forgejo-signing-key = {
        path = "/var/lib/forgejo/.ssh/signing";
        owner = "forgejo";
        group = "forgejo";
      };
      forgejo-oidc.restartUnits = [ "forgejo.service" ];
    };
  };

  flake.modules.nixos.studentactivities-git-01 =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      inherit (config.services.forgejo) stateDir;
      forgejo = lib.getExe config.services.forgejo.package;
      signingKeyPub = "${config.sops.secrets.forgejo-signing-key.path}.pub";
      tenant = "e36ee38f-91b8-4dca-9b13-caa5360c9714";
    in
    {
      services.forgejo.settings = {
        DEFAULT.APP_NAME = "CMU Git";

        server = {
          DOMAIN = git.FQDN;
          ROOT_URL = "https://${git.FQDN}/";
          # Metrics for Prometheus over the tailnet
          HTTP_ADDR = "0.0.0.0";
          HTTP_PORT = git.PROXY.port;
          # git SSH over the host sshd on port 22
          SSH_PORT = 22;
          SSH_DOMAIN = git.FQDN;
        };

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

        mailer = {
          ENABLED = true;
          PROTOCOL = "smtps";
          SMTP_ADDR = "smtp.mx.cloudflare.net";
          SMTP_PORT = 465;
          USER = "api_token";
          FROM = "CMU Git <noreply@cmu.dev>";
        };

        oauth2_client = {
          OPENID_CONNECT_SCOPES = "email profile";
          ENABLE_AUTO_REGISTRATION = true;
          # Andrew ID from the UPN
          USERNAME = "preferred_username";
        };

        # Only mldsa44-ed25519 keys, like the rest of sshd
        "ssh.minimum_key_sizes" = {
          ED25519 = -1;
          ED25519-SK = -1;
          ECDSA = -1;
          ECDSA-SK = -1;
          RSA = -1;
        };

        storage = {
          STORAGE_TYPE = "minio";
          MINIO_ENDPOINT = s3.FQDN;
          MINIO_USE_SSL = true;
          MINIO_BUCKET = "studentactivities-forgejo";
          MINIO_BUCKET_LOOKUP = "path";
          MINIO_LOCATION = "us-east-1";
        };
      };

      systemd.tmpfiles.rules = [
        "d ${stateDir}/.ssh 0700 forgejo forgejo -"
        "L+ ${signingKeyPub} - - - - ${./signing.pub}"
      ];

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

      systemd.services.forgejo = {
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
        environment = {
          "FORGEJO__storage__MINIO_ACCESS_KEY_ID__FILE" = "/run/credentials/forgejo.service/storage_access";
          "FORGEJO__storage__MINIO_SECRET_ACCESS_KEY__FILE" =
            "/run/credentials/forgejo.service/storage_secret";
          "FORGEJO__mailer__PASSWD__FILE" = "/run/credentials/forgejo.service/smtp";
        };

        # ssh-keygen for SSH commit signing
        path = [ pkgs.openssh ];

        serviceConfig.LoadCredential = [ "oidc:${config.sops.secrets.forgejo-oidc.path}" ];

        # Entra client secrets expire and get replaced in the forgejo-oidc secret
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
            --admin-group Admins.Forgejo.Apps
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
    };

  # Backed up by infra-01
  flake.modules.nixos.scottylabs-infra-01.scottylabs.backup.garage.studentactivities-forgejo.exclude =
    [
      "repo-archive/**"
      "actions_log/**"
    ];

  tofu.studentactivities-forgejo = {
    imports = [ config.flake.modules.terranix.grouper ];

    # Grants site admin on git.andrew.cmu.edu through Entra's groups claim
    resource.grouper_group.admins.name = "Apps:Forgejo:Admins";

    resource.grouper_group_members.admins = {
      group = "\${grouper_group.admins.id}";
      subjects.ldap = [
        "apallati"
        "meribyte"
      ];
    };
  };

  tofu.garage = {
    resource.garage_bucket.studentactivities_forgejo.global_alias = "studentactivities-forgejo";

    resource.garage_key.studentactivities_forgejo.name = "studentactivities-forgejo";

    resource.garage_bucket_permission.studentactivities_forgejo = {
      access_key_id = "\${garage_key.studentactivities_forgejo.id}";
      bucket_id = "\${garage_bucket.studentactivities_forgejo.id}";
      read = true;
      write = true;
      owner = false;
    };

    resource.vault_kv_secret_v2.studentactivities_forgejo_storage = {
      mount = "secret";
      name = "infra/studentactivities-forgejo-storage";
      data_json = "\${jsonencode({ MINIO_ACCESS_KEY_ID = garage_key.studentactivities_forgejo.id, MINIO_SECRET_ACCESS_KEY = garage_key.studentactivities_forgejo.secret_access_key })}";
    };
  };
}
