{ config, data, ... }:
{
  flake.modules.nixos.studentactivities-git-01-vaultwarden =
    { config, ... }:

    let
      tenant = "e36ee38f-91b8-4dca-9b13-caa5360c9714";
      clientId = "9a2a4503-9444-44c6-be68-92f1638286b7";
    in
    {
      sops.secrets.vaultwarden-oidc.restartUnits = [
        "vaultwarden.service"
        "caddy.service"
      ];
      sops.secrets.vaultwarden-sso-jwt.restartUnits = [ "caddy.service" ];

      services.vaultwarden = {
        enable = true;
        dbBackend = "postgresql";

        config = {
          DOMAIN = "https://vault.andrew.cmu.edu";
          SIGNUPS_ALLOWED = false;
          INVITATIONS_ALLOWED = true;
          SHOW_PASSWORD_HINT = false;
          LOG_LEVEL = "info";
          EXTENDED_LOGGING = true;
          ROCKET_ADDRESS = "127.0.0.1";
          ROCKET_PORT = data.ports.vaultwarden;
          IP_HEADER = "X-Forwarded-For";

          # CMU login through Entra
          SSO_ENABLED = true;
          SSO_ONLY = true;
          SSO_AUTHORITY = "https://login.microsoftonline.com/${tenant}/v2.0";
          SSO_CLIENT_ID = clientId;
          SSO_CLIENT_SECRET_FILE = "/run/credentials/vaultwarden.service/oidc";
          SSO_SCOPES = "email profile offline_access";
          SSO_ALLOW_UNKNOWN_EMAIL_VERIFICATION = true; # Entra doesn't set email_verified
          DISABLE_ADMIN_TOKEN = true; # /admin behind caddy-sso

          # SMTP
          SMTP_HOST = "smtp.mx.cloudflare.net";
          SMTP_FROM = "noreply@cmu.dev";
          SMTP_FROM_NAME = "CMU Vaultwarden";
          SMTP_SECURITY = "force_tls";
          SMTP_PORT = 465;
          SMTP_USERNAME = "api_token";
          SMTP_PASSWORD_FILE = "/run/credentials/vaultwarden.service/smtp";
          SMTP_TIMEOUT = 15;

          DATABASE_URL = "postgresql:///vaultwarden?host=/run/postgresql";
        };
      };

      scottylabs.backup.paths.vaultwarden.paths = [
        "/var/lib/vaultwarden/attachments"
        "/var/lib/vaultwarden/rsa_key.pem"
      ];

      systemd.services.vaultwarden = {
        vault.infraSecrets.smtp = {
          path = "cloudflare-smtp";
          key = "TOKEN";
        };

        serviceConfig.LoadCredential = [ "oidc:${config.sops.secrets.vaultwarden-oidc.path}" ];
      };

      scottylabs.caddy.sso.sites.vaultwarden = {
        domain = "vault.andrew.cmu.edu";
        protectedPaths = [ "/admin*" ];
        metadataUrl = "https://login.microsoftonline.com/${tenant}/v2.0/.well-known/openid-configuration";
        inherit clientId;
        group = "Admins.Vaultwarden.Apps";
        secretFiles = {
          oidc = config.sops.secrets.vaultwarden-oidc.path;
          jwt = config.sops.secrets.vaultwarden-sso-jwt.path;
        };
      };

      services.caddy = {
        enable = true;
        virtualHosts."vault.andrew.cmu.edu".extraConfig = ''
          reverse_proxy 127.0.0.1:${toString data.ports.vaultwarden}
        '';
      };

      scottylabs.postgresql.databases = [ "vaultwarden" ];
    };

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.studentactivities-vaultwarden = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.grouper
          {
            terraform.backend.s3.key = "services/studentactivities-vaultwarden.tfstate";

            # Grants access to vault.andrew.cmu.edu's admin panel through Entra's groups claim
            resource.grouper_group.admins.name = "Apps:Vaultwarden:Admins";

            resource.grouper_group_members.admins = {
              group = "\${grouper_group.admins.id}";
              subjects.ldap = [
                "apallati"
                "meribyte"
              ];
            };
          }
        ];
      };
    };
}
