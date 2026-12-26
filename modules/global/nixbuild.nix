{
  config,
  data,
  lib,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) cache;
  caches = data.caches ++ [
    {
      url = "https://${cache.FQDN}";
      public_key = config.dns.hosts.${cache.HOST}.CACHE;
    }
  ];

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
            IdentityFile ${config.sops.secrets.nixbuild-ssh-key.path}
            SetEnv NIXBUILDNET_SUBSTITUTERS=${substituters} NIXBUILDNET_TRUSTED_PUBLIC_KEYS=${trustedPublicKeys}
        '';
      };
    };
in
{
  dns.node =
    { config, ... }:
    {
      SECRETS.nixbuild-ssh-key = lib.mkIf (config.SYSTEM != null) { file = "all"; };
    };

  flake.modules.nixos.global = nixbuild;
  flake.modules.darwin.global = nixbuild;
}
