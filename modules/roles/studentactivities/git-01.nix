{ config, ... }:
{
  flake.modules.nixos.studentactivities-git-01.imports = with config.flake.modules.nixos; [
    # Platform
    campus-cloud

    # Common
    postgresql

    # Services
    studentactivities-git-01-configuration
    studentactivities-git-01-forgejo
    studentactivities-git-01-vaultwarden
  ];
}
