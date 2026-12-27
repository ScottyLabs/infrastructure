{ inputs, ... }:

{
  imports = [ inputs.kennel.flakeModules.default ];

  perSystem =
    {
      config,
      lib,
      pkgs,
      system,
      ...
    }:
    {
      scottylabs = {
        project.name = "infrastructure";

        docs.generated."src/governance/schemas" = pkgs.runCommand "governance-schemas" { } ''
          ${lib.getExe config.packages.governance} schema --output-dir $out
        '';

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
          # TODO: remove once macOS has OpenSSH 10.6
          pkgs.openssh
        ];
      };

      treefmt.settings.global.excludes = [
        ".sops.yaml"
        ".tack/default.nix"
        "secrets/**"
      ];
    };
}
