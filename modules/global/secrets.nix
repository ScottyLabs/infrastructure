{ inputs, ... }:
let
  secrets =
    { config, ... }:
    {
      sops = {
        defaultSopsFile =
          ../../secrets + "/${config.scottylabs.organization}/${config.networking.hostName}.yaml";

        age = {
          keyFile = "/var/lib/sops-nix/key.txt";
          sshKeyPaths = [ ];
        };
        gnupg.sshKeyPaths = [ ];
      };
    };
in
{
  flake.modules.nixos.secrets.imports = [
    inputs.sops-nix.nixosModules.sops
    secrets
  ];

  flake.modules.darwin.secrets.imports = [
    inputs.sops-nix.darwinModules.sops
    secrets
  ];
}
