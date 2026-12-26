{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) vault;
in
{
  flake.dns.org.scottylabs.vault = {
    HOST = "scottylabs-infra-01";
    PROXY.port = 8222;
    STATE = "vaultwarden";
    COMMENT = "Vaultwarden";
    PROBE.path = "/alive";
    SECRETS.vaultwarden = {
      owner = "vaultwarden";
      restartUnits = [ "vaultwarden.service" ];
    };
  };

  flake.modules.nixos.scottylabs-infra-01 =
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

          # SMTP
          SMTP_HOST = "smtp.mx.cloudflare.net";
          SMTP_FROM = "noreply@scottylabs.org";
          SMTP_FROM_NAME = "ScottyLabs Vaultwarden";
          SMTP_SECURITY = "force_tls";
          SMTP_PORT = 465;
          SMTP_USERNAME = "api_token";
          SMTP_PASSWORD_FILE = "/run/credentials/vaultwarden.service/smtp";
          SMTP_TIMEOUT = 15;

          DATABASE_URL = "postgresql:///vaultwarden?host=/run/postgresql";
        };

        # ADMIN_TOKEN
        environmentFile = config.sops.secrets.vaultwarden.path;
      };

      scottylabs.backup.paths.vaultwarden.paths = [
        "/var/lib/vaultwarden/attachments"
        "/var/lib/vaultwarden/rsa_key.pem"
      ];

      systemd.services.vaultwarden.vault.infraSecrets.smtp = {
        path = "cloudflare-smtp";
        key = "TOKEN";
      };

      scottylabs.postgresql.databases = [ "vaultwarden" ];
    };
}
