{ config, ... }:
{
  flake.dns.org.scottylabs.mac-02 = {
    SYSTEM = {
      platform = "aarch64-darwin";
      organization = "scottylabs";
      bastion = "scottylabs-infra-01";
    };
    A = "172.24.96.249";
    CACHE = "mac-02.scottylabs.org-2:fz/saIPBiovXl5iaFiPKmAMMkRG2K32921C4wUg/JpE=";
  };

  flake.modules.darwin.scottylabs-mac-02 = {
    imports = with config.flake.modules.darwin; [
      occ
      darwin-builder
      homebrew
    ];

    system.primaryUser = "scottylabs";
    system.stateVersion = 6;
  };
}
