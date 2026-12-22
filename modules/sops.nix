{
  data,
  inputs,
  lib,
  ...
}:
let
  hosts = builtins.attrValues (inputs.self.nixosConfigurations // inputs.self.darwinConfigurations);
  admins = map (user: user.age) (builtins.attrValues data.users);

  reads = lib.concatMap (
    host:
    map (secret: {
      file = lib.removePrefix "${inputs.self}/" (toString secret.sopsFile);
      recipient =
        data.hosts.${host.config.scottylabs.organization}.${host.config.networking.hostName}.age;
    }) (builtins.attrValues host.config.sops.secrets)
  ) hosts;

  sopsConfig.creation_rules = lib.mapAttrsToList (file: fileReads: {
    path_regex = "^${lib.escapeRegex file}$";
    key_groups = [
      { age = map lib.fileContents (admins ++ lib.unique (map (read: read.recipient) fileReads)); }
    ];
  }) (lib.groupBy (read: read.file) reads);
in
{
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
