{ config, ... }:
let
  inherit (config.flake.dns.org.doggylabs) matrix;
in
{
  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      lib,
      ...
    }:

    {
      # Serve bridge public media on the matrix domain
      services.caddy.virtualHosts.${matrix.FQDN}.extraConfig = lib.mkBefore ''
        handle /_mautrix/publicmedia/* {
          reverse_proxy 127.0.0.1:${toString config.services.mautrix-slack.settings.appservice.port}
        }
        handle /mautrix-discord/* {
          reverse_proxy 127.0.0.1:${toString config.services.mautrix-discord.settings.appservice.port}
        }
      '';
    };
}
