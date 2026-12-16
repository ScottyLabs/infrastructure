{ config, inputs, ... }:
{
  # Base layer composed onto every host
  flake.modules.nixos.global = {
    imports =
      (with config.flake.modules.nixos; [
        alloy
        backup
        base
        btrfs
        caddy
        caddy-sso
        cadvisor
        cloudflared
        falcon-sensor
        harmonia
        iets
        ip-address
        ncro
        nixbuild
        node-exporter
        observability-agents
        otel-collector
        shell
        ssh
        systemd-exporter
        systemd-vaultd
        tailnet-client
      ])
      ++ [
        inputs.home-manager.nixosModules.home-manager
        inputs.agenix.nixosModules.default
        inputs.disko.nixosModules.disko

        inputs.srvos.nixosModules.server
        inputs.srvos.nixosModules.mixins-terminfo
        inputs.srvos.nixosModules.mixins-trusted-nix-caches
      ];
  };

  # Base layer composed onto every darwin host
  flake.modules.darwin.global = {
    imports = [
      config.flake.modules.darwin.falcon-sensor
      config.flake.modules.darwin.harmonia
      config.flake.modules.darwin.iets
      config.flake.modules.darwin.ip-address
      config.flake.modules.darwin.ncro
      config.flake.modules.darwin.nixbuild
      config.flake.modules.darwin.node-exporter
      config.flake.modules.darwin.shell
      config.flake.modules.darwin.ssh
      config.flake.modules.darwin.tailnet-client
      inputs.home-manager.darwinModules.home-manager
      inputs.agenix.darwinModules.default
      inputs.nix-homebrew.darwinModules.nix-homebrew
    ];

    # Nix
    nix.settings.experimental-features = "nix-command flakes";
  };
}
