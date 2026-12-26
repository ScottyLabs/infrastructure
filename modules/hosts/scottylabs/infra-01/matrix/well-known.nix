{ config, ... }:
let
  inherit (config.flake.dns.org) doggylabs;

  clientConfig = {
    "m.homeserver".base_url = "https://${doggylabs.matrix.FQDN}";
    "m.identity_server" = { };
  };
in
{
  flake.modules.nixos.scottylabs-infra-01 = {
    services.caddy.virtualHosts.${doggylabs.FQDN}.extraConfig = ''
      header /.well-known/matrix/* Content-Type application/json
      header /.well-known/matrix/* Access-Control-Allow-Origin *

      respond /.well-known/matrix/client `${builtins.toJSON clientConfig}` 200
    '';
  };
}
