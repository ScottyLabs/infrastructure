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

        node = {
          enable = true;
          dirs = [ "modules/hosts/scottylabs/infra-01/spectrum-proxy" ];
        };

        shell.packages = [
          inputs.colmena.packages.${system}.colmena
          pkgs.age
          # TODO: remove once macOS has OpenSSH 10.6
          pkgs.openssh
          pkgs.sops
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

      treefmt.settings.global.excludes = [
        ".sops.yaml"
        ".tack/default.nix"
        "secrets/**"
      ];
    };
}
