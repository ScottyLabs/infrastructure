{
  config,
  data,
  inputs,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;
  inherit (config.dns) hosts nodes;

  admins = map (user: user.age) (lib.attrValues data.users);
  secretsOn = id: map (node: node.SECRETS) (lib.filter (node: node.HOST == id) nodes);

  reads = lib.concatLists (
    lib.mapAttrsToList (
      id: host:
      map (secret: {
        file = "secrets/${secret.file}.yaml";
        recipient = host.AGE;
      }) (lib.concatMap lib.attrValues (secretsOn id))
    ) hosts
  );

  sopsConfig.creation_rules = lib.mapAttrsToList (file: fileReads: {
    path_regex = "^${lib.escapeRegex file}$";
    key_groups = [
      { age = map lib.fileContents (admins ++ lib.unique (map (read: read.recipient) fileReads)); }
    ];
  }) (lib.groupBy (read: read.file) reads);

  sops =
    { host, ... }:
    {
      sops = {
        secrets = lib.mkMerge (
          map (lib.mapAttrs (
            _: secret:
            {
              sopsFile = ../secrets + "/${secret.file}.yaml";
            }
            // lib.filterAttrs (_: value: value != null && value != [ ]) (removeAttrs secret [ "file" ])
          )) (secretsOn host.HOST)
        );

        age = {
          keyFile = "/var/lib/sops-nix/key.txt";
          sshKeyPaths = [ ];
        };
        gnupg.sshKeyPaths = [ ];
      };
    };

  setting =
    description:
    mkOption {
      type = types.nullOr types.str;
      default = null;
      inherit description;
    };
in
{
  dns.node =
    { config, ... }:
    {
      options.SECRETS = mkOption {
        default = { };
        description = "Secrets that HOST decrypts for this name";
        type = types.attrsOf (
          types.submodule {
            options = {
              file = mkOption {
                type = types.str;
                default =
                  let
                    inherit (hosts.${config.HOST}) SYSTEM;
                  in
                  "${SYSTEM.organization}/${SYSTEM.name}";
                description = "Name of the file in secrets/";
              };
              key = setting "Key in the file";
              owner = setting "Owner of the decrypted file";
              group = setting "Group of the decrypted file";
              mode = setting "Mode of the decrypted file";
              path = setting "Path of the decrypted file";
              restartUnits = mkOption {
                type = types.listOf types.str;
                default = [ ];
                description = "Units to restart when the secret changes";
              };
            };
          }
        );
      };
    };

  flake.modules.nixos.global.imports = [
    inputs.sops-nix.nixosModules.sops
    sops
  ];

  flake.modules.darwin.global.imports = [
    inputs.sops-nix.darwinModules.sops
    sops
  ];

  perSystem =
    { pkgs, ... }:
    let
      generated = (pkgs.formats.yaml { }).generate "sops.yaml" sopsConfig;
    in
    {
      packages.sops-config = generated;

      checks.sops-config =
        pkgs.runCommand "sops-config" { }
          "diff -u ${../.sops.yaml} ${generated} > $out";

      # Use a consistent path across macOS and Linux
      scottylabs.shell.exports = ''
        export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
      '';

      scottylabs.shell.packages = [
        (pkgs.writeShellApplication {
          name = "update-sops-config";
          # path: includes uncommitted files
          text = ''
            root=$(git rev-parse --show-toplevel)
            cp --no-preserve=mode "$(nix build --no-link --print-out-paths "path:$root#sops-config")" "$root/.sops.yaml"
          '';
        })
      ];
    };
}
