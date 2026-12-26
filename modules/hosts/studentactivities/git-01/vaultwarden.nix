{ config, ... }:
let
  inherit (config.flake.dns.edu.cmu.andrew) vault;
  tenant = "e36ee38f-91b8-4dca-9b13-caa5360c9714";
  clientId = "9a2a4503-9444-44c6-be68-92f1638286b7";
in
{
  flake.dns.edu.cmu.andrew.vault = {
    HOST = "studentactivities-git-01";
    PROXY.port = 8222;
    PROBE.path = "/alive";
    SECRETS = {
      vaultwarden-oidc.restartUnits = [
        "vaultwarden.service"
        "caddy.service"
      ];
      vaultwarden-sso-jwt.restartUnits = [ "caddy.service" ];
    };
    SSO = {
      id = "vaultwarden";
      protectedPaths = [ "/admin*" ];
      group = "Admins.Vaultwarden.Apps";
      provider = {
        metadataUrl = "https://login.microsoftonline.com/${tenant}/v2.0/.well-known/openid-configuration";
        inherit clientId;
        clientSecret = "vaultwarden-oidc";
        sessionKey = "vaultwarden-sso-jwt";
      };
    };
  };

  flake.modules.nixos.studentactivities-git-01 =
    { config, ... }:

    {
      services.vaultwarden = {
        enable = true;
        dbBackend = "postgresql";

        config = {
          DOMAIN = "https://${vault.FQDN}";
          SIGNUPS_ALLOWED = false;
          INVITATIONS_ALLOWED = true;
          SHOW_PASSWORD_HINT = false;
          LOG_LEVEL = "info";
          EXTENDED_LOGGING = true;
          ROCKET_ADDRESS = "127.0.0.1";
          ROCKET_PORT = vault.PROXY.port;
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

      scottylabs.postgresql.databases = [ "vaultwarden" ];
    };

  tofu.studentactivities-vaultwarden = {
    imports = [ config.flake.modules.terranix.grouper ];

    # Grants access to vault.andrew.cmu.edu's admin panel through Entra's groups claim
    resource.grouper_group.admins.name = "Apps:Vaultwarden:Admins";

    resource.grouper_group_members.admins = {
      group = "\${grouper_group.admins.id}";
      subjects.ldap = [
        "apallati"
        "meribyte"
      ];
    };
  };
}
