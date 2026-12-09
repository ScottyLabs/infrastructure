{ config, ... }:
{
  flake.modules.darwin.scottylabs-mac-02.imports = with config.flake.modules.darwin; [
    # Platform
    occ

    # Common
    darwin-builder
    homebrew

    # Services
    scottylabs-mac-02-configuration
  ];
}
