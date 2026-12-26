{ config, ... }:
{
  flake.dns.org.thetartan.www-04 = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "thetartan";
    };
    A = "128.2.24.104";
    CACHE = "www-04.thetartan.org-2:IcjMFITvaHyWRrF3HDfZX/gEvUNVgxJSMNaiDlMS/Tg=";
  };

  flake.modules.nixos.thetartan-www-04 = {
    imports = [ config.flake.modules.nixos.campus-cloud ];

    system.stateVersion = "26.11";
  };
}
