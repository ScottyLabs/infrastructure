{ inputs, ... }:

{
  imports = [ inputs.kennel.flakeModules.default ];

  perSystem =
    {
      helpers,
      pkgs,
      system,
      ...
    }:
    {
      scottylabs = {
        project.name = "infrastructure";

        shell.packages = [
          inputs.colmena.packages.${system}.colmena
          pkgs.zensical
        ];
      };

      sites.docs = {
        package = helpers.buildZensical {
          src = ../sites/docs;
          name = "infrastructure-docs";
        };
        customDomain = "docs.infrastructure.scottylabs.org";
      };

      treefmt.settings.global.excludes = [ ".tack/default.nix" ];
    };
}
