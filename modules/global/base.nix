{ data, ... }:
let
  gcOptions = "--delete-older-than ${data.retention.nixStore.d}";
  freeSpace = {
    min-free = 10 * 1024 * 1024 * 1024;
    max-free = 20 * 1024 * 1024 * 1024;
  };
in
{
  flake.modules.nixos.base =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    {
      environment.systemPackages = with pkgs; [
        opentofu
      ];

      # Shell
      programs.zsh = {
        enable = true;
        enableCompletion = true;
      };

      users.defaultUserShell = pkgs.zsh;

      # Non-wheel sudo for btrbk snapshots
      security.sudo.execWheelOnly = lib.mkForce false;

      # Regional
      i18n.defaultLocale = "en_US.UTF-8";
      console.keyMap = "us";

      # Nix
      nix.gc = {
        automatic = true;
        dates = "daily";
        options = gcOptions;
        persistent = true;
      };

      nix.settings = freeSpace;

      # Local journal buffer only, alloy stores history in Loki
      services.journald.settings.Journal.SystemMaxUse = "500M";

      assertions = [
        {
          assertion = config.disko.devices != { };
          message = "Each host must import a platform module that provides a disk configuration (e.g., campus-cloud)";
        }
      ];
    };

  flake.modules.darwin.base = {
    nix.gc = {
      automatic = true;
      # daily, as above
      interval = [
        {
          Hour = 0;
          Minute = 0;
        }
      ];
      options = gcOptions;
    };

    nix.settings = freeSpace;
  };
}
