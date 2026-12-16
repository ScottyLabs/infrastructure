{
  data,
  inputs,
  lib,
  ...
}:
let
  harmoniaCaches = lib.concatMap (
    host:
    let
      inherit (host.config.scottylabs) harmonia organization;
    in
    lib.optional (harmonia.publicDomain != null) {
      url = "https://${harmonia.publicDomain}";
      public_key = data.hosts.${organization}.${host.config.networking.hostName}.cache;
    }
  ) (builtins.attrValues (inputs.self.nixosConfigurations // inputs.self.darwinConfigurations));
  caches = data.caches ++ harmoniaCaches;

  substituters = lib.concatMapStringsSep "," (cache: cache.url) caches;
  trustedPublicKeys = lib.concatMapStringsSep "," (cache: cache.public_key) caches;

  features = [
    "benchmark"
    "big-parallel"
    "ca-derivations"
    "nixos-test"
    "uid-range"
  ];

  nixbuild =
    { config, ... }:

    {
      age.secrets.nixbuild-ssh-key = {
        file = ../../secrets/nixbuild-ssh-key.age;
        mode = "0400";
      };

      nix = {
        distributedBuilds = true;
        buildMachines = [
          {
            hostName = "eu.nixbuild.net";
            protocol = "ssh-ng";
            system = "x86_64-linux";
            maxJobs = 100;
            supportedFeatures = features ++ [ "kvm" ];
          }
          {
            hostName = "eu.nixbuild.net";
            protocol = "ssh-ng";
            system = "aarch64-linux";
            maxJobs = 100;
            supportedFeatures = features;
          }
        ];

        settings.builders-use-substitutes = true;
      };

      programs.ssh = {
        knownHosts.nixbuild = {
          hostNames = [ "eu.nixbuild.net" ];
          publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPIQCZc54poJ8vqawd8TraNryQeJnvH1eLpIDgbiqymM";
        };
        # Lets root reach the nixbuild.net admin shell
        extraConfig = ''
          Host eu.nixbuild.net
            ServerAliveInterval 60
            IdentityFile ${config.age.secrets.nixbuild-ssh-key.path}
            SetEnv NIXBUILDNET_SUBSTITUTERS=${substituters} NIXBUILDNET_TRUSTED_PUBLIC_KEYS=${trustedPublicKeys}
        '';
      };
    };
in
{
  flake.modules.nixos.nixbuild = nixbuild;
  flake.modules.darwin.nixbuild = nixbuild;
}
