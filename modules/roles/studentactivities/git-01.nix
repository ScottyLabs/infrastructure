{ config, ... }:
{
  flake.modules.nixos.studentactivities-git-01.imports = with config.flake.modules.nixos; [
    # Platform
    campus-cloud

    # Services
    studentactivities-git-01-configuration
  ];
}
