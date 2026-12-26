{ config, ... }:
{
  flake.dns.org.scottylabs.signage-01 = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "scottylabs";
      bastion = "scottylabs-infra-01";
    };
    A = "172.24.97.209";
    CACHE = "signage-01.scottylabs.org-2:jOnSR7gcORIOlEvdra3/sjCiUqw3WAgQdMJjiP1oj2I=";
  };

  flake.modules.nixos.scottylabs-signage-01 = {
    imports = [ config.flake.modules.nixos.mele-cyber-x1 ];

    # Enable fonts for kiosk Firefox rendering that srvos server profile disables
    fonts.fontconfig.enable = true;

    system.stateVersion = "25.11";
  };
}
