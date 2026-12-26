{ config, ... }:
{
  flake.dns.org.scottylabs.mac-01 = {
    SYSTEM = {
      platform = "aarch64-darwin";
      organization = "scottylabs";
      bastion = "scottylabs-infra-01";
    };
    A = "172.26.160.112";
    CACHE = "mac-01.scottylabs.org-2:F0vKsmZx6cSWQuTEVzETCE+Dg4/wPf44v7d449oKycg=";
  };

  flake.modules.darwin.scottylabs-mac-01 = {
    imports = with config.flake.modules.darwin; [
      darwin
      darwin-builder
      homebrew
    ];

    system.primaryUser = "scottylabs";
    system.stateVersion = 6;

    # not supported on virtual Macs
    power.restartAfterPowerFailure = true;
  };
}
