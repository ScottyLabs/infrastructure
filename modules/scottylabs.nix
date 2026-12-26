{ inputs, ... }:

{
  imports = [ inputs.kennel.flakeModules.default ];

  perSystem =
    {
      config,
      helpers,
      lib,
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
          # TODO: https://github.com/serokell/deploy-rs/issues/413
          (inputs.deploy-rs.packages.${system}.deploy-rs.overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [ ./deploy-rs-lix.patch ];
          }))
          pkgs.age
          pkgs.sops
          pkgs.zensical
          # TODO: remove once macOS has OpenSSH 10.6
          pkgs.openssh
        ];
      };

      sites.docs = {
        package = helpers.buildZensical {
          src = pkgs.runCommand "infrastructure-docs-src" { } ''
            cp -r --no-preserve=mode ${../sites/docs} "$out"
            ${lib.getExe config.packages.governance} schema --output-dir "$out/src/governance/schemas"
          '';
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
