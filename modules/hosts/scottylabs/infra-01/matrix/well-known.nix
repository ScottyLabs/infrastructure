{
  flake.modules.nixos.scottylabs-infra-01-well-known =
    {
      config,
      lib,
      ...
    }:

    let
      cfg = config.scottylabs.matrix;

      clientConfig = {
        "m.homeserver".base_url = "https://${cfg.matrixDomain}";
        "m.identity_server" = { };
      };
    in
    {
      config = lib.mkIf cfg.enable {
        services.caddy.virtualHosts.${cfg.domain}.extraConfig = ''
          header /.well-known/matrix/* Content-Type application/json
          header /.well-known/matrix/* Access-Control-Allow-Origin *

          respond /.well-known/matrix/client `${builtins.toJSON clientConfig}` 200
        '';
      };
    };
}
