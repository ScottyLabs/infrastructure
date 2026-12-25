{ data, inputs, ... }:
let
  listen = "127.0.0.1:${toString data.ports.ncro}";

  ncro =
    { lib, ... }:

    {
      services.ncro = {
        enable = true;
        settings = {
          server = { inherit listen; };

          upstreams = data.caches;

          cache = {
            db_path = "/var/lib/ncro/routes.db";
            negative_ttl = "10m";
          };

          logging = {
            level = "info";
            format = "json";
          };
        };
      };

      # Route all substitution on this host through ncro
      nix.settings.substituters = lib.mkForce [ "http://${listen}" ];
      # ncro's negative_ttl already covers misses
      nix.settings.narinfo-cache-negative-ttl = 0;
    };
in
{
  flake.modules.nixos.ncro = {
    imports = [
      inputs.ncro.nixosModules.ncro
      ncro
    ];
  };

  flake.modules.darwin.ncro = {
    imports = [
      inputs.ncro.darwinModules.ncro
      ncro
    ];

    # ncro's default 536 belongs to _harmonia in nix-darwin
    users.users._ncro.uid = 537;
    users.groups._ncro.gid = 537;
  };
}
