{ config, ... }:
{
  flake.modules.nixos.studentgovernment-elect-01.imports = with config.flake.modules.nixos; [
    # Platform
    campus-cloud

    # Services
    studentgovernment-elect-01-configuration
  ];
}
