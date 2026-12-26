{ config, ... }:
{
  flake.dns.org.scottylabs.ci-01 = {
    SYSTEM = {
      platform = "aarch64-linux";
      organization = "scottylabs";
      bastion = "scottylabs-infra-01";
    };
    A = "172.24.97.83";
    CACHE = "ci-01.scottylabs.org-2:SnuaBYoM/7x8lvHBG84v5j4wH5VQrpUzxGnn86oHZOY=";
  };

  flake.modules.nixos.scottylabs-ci-01 = {
    imports = [ config.flake.modules.nixos.occ ];

    system.stateVersion = "26.11";
  };
}
