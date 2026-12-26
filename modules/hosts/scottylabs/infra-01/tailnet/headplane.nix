{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) headplane headscale;
in
{
  flake.dns.org.scottylabs.headplane = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 3100;
      anubis = true;
    };
    STATE = "headscale";
    COMMENT = "Headplane web UI for Headscale";
    PROBE.path = "/admin/healthz";
    OIDC = {
      name = "Headplane";
      redirects = [ "/admin/oidc/callback" ];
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
      headscaleConfigForHeadplane = (pkgs.formats.yaml { }).generate "headscale.yml" (
        lib.recursiveUpdate config.services.headscale.settings {
          tls_cert_path = "";
          tls_key_path = "";
        }
      );
    in
    {
      scottylabs.backup.sqlite.headplane = "${config.services.headplane.settings.server.data_path}/hp_persist.db";

      services.headplane = {
        enable = true;
        settings = {
          server = {
            host = "127.0.0.1";
            inherit (headplane.PROXY) port;
            cookie_secret_path = "/run/credentials/headplane.service/cookie";
            base_url = "https://${headplane.FQDN}";
          };

          headscale = {
            url = "https://${headscale.FQDN}";
            config_path = "${headscaleConfigForHeadplane}";
            config_strict = false;
            api_key_path = "/run/credentials/headplane.service/apikey";
          };

          oidc = {
            enabled = true;
            inherit (config.services.headscale.settings.oidc) issuer;
            client_id = "headplane";
            client_secret_path = "/run/credentials/headplane.service/oidc";
            disable_api_key_login = false;
          };

          integration = {
            proc.enabled = true;
            agent = {
              enabled = true;
            };
          };
        };
      };

      systemd.services.headplane = {
        vault.infraSecrets = {
          oidc = {
            path = "headplane-oidc";
            key = "CLIENT_SECRET";
          };
          cookie = {
            path = "headplane-cookie";
            key = "SECRET";
          };
          apikey = {
            path = "headplane-api-key";
            key = "API_KEY";
          };
        };
        after = [
          "headscale.service"
        ];
        wants = [
          "headscale.service"
        ];
      };
    };
}
