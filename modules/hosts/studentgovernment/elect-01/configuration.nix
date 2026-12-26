{ config, ... }:
{
  flake.dns.edu.cmu.andrew.elect-01 = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "studentgovernment";
    };
    A = "128.2.24.107";
    CACHE = "elect-01.andrew.cmu.edu-2:zjkixKVCGZNmCgw/MU+la9R05hHxBYazOT+AzXWcskE=";
  };

  flake.modules.nixos.studentgovernment-elect-01 = {
    imports = [ config.flake.modules.nixos.campus-cloud ];

    system.stateVersion = "26.11";
  };
}
