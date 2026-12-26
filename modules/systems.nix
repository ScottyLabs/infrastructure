{
  config,
  inputs,
  lib,
  ...
}:
let
  nixos = config.flake.modules.nixos;
  darwin = config.flake.modules.darwin;
  inherit (config.dns) hosts;

  isDarwin = host: host.SYSTEM.isDarwin;
  nixosHosts = lib.filterAttrs (_: host: !isDarwin host) hosts;
  darwinHosts = lib.filterAttrs (_: isDarwin) hosts;

  specialArgs = { inherit inputs; };

  identity = host: {
    networking.hostName = host.SYSTEM.name;
    _module.args = { inherit host; };
  };

  modulesFor = id: host: [
    nixos.${id}
    nixos.global
    (identity host)
  ];

  darwinModulesFor = id: host: [
    darwin.${id}
    darwin.global
    (identity host)
  ];

  sshUser = "deploy";

  sshOptionsFor =
    host:
    lib.optionals (host.SYSTEM.bastion != null) [
      "-J"
      "${sshUser}@${hosts.${host.SYSTEM.bastion}.FQDN}"
    ];

  configurationFor =
    id: host:
    if isDarwin host then
      config.flake.darwinConfigurations.${id}
    else
      config.flake.nixosConfigurations.${id};

  # nixbot deploys from infra-01, an x86_64-linux host
  effectPkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  effects = inputs.nixbot.lib.effects { pkgs = effectPkgs; };
  knownHosts = effectPkgs.writeText "known_hosts" (
    lib.concatLines (lib.mapAttrsToList (_: host: "${host.FQDN} ${lib.fileContents host.SSH}") hosts)
  );

  # copies a host's system to it and switches to it
  deployEffect =
    id: host:
    let
      inherit (configurationFor id host) config;
      inherit (config.system.build) toplevel;
      ssh = {
        destination = "${sshUser}@${host.FQDN}";
        sshOptions = lib.concatStringsSep " " (sshOptionsFor host);
      };
      common = {
        name = "deploy-${id}";
        lock = "deploy-${id}";
        when.changed.toplevel = "${toplevel}";
        # nixbot restarts when its own host switches
        after = lib.optionals (config.services.nixbot.enable or false) (
          map (other: [
            "default"
            other
          ]) (lib.attrNames (removeAttrs hosts [ id ]))
        );
        secretsMap.ssh = "deploy-ssh";
        userSetupScript = ''
          writeSSHKey ssh ~/.ssh/id_mldsa44_ed25519
          cp ${knownHosts} ~/.ssh/known_hosts
        '';
      };
    in
    if isDarwin host then
      effects.runNixDarwin (common // { inherit config ssh; })
    else
      effects.mkEffect (
        common
        // {
          inputs = [ effectPkgs.openssh ];
          effectScript = effects.ssh ssh ''
            set -euo pipefail
            sudo nix-env -p /nix/var/nix/profiles/system --set ${toplevel}
            sudo systemd-run --collect --no-ask-password --quiet --service-type=exec \
              --unit=nixbot-switch-to-configuration --wait \
              ${toplevel}/bin/switch-to-configuration switch
          '';
        }
      );
in
{
  flake.nixosConfigurations = lib.mapAttrs (
    id: host:
    inputs.nixpkgs.lib.nixosSystem {
      system = host.SYSTEM.platform;
      inherit specialArgs;
      modules = modulesFor id host;
    }
  ) nixosHosts;

  flake.darwinConfigurations = lib.mapAttrs (
    id: host:
    inputs.nix-darwin.lib.darwinSystem {
      inherit specialArgs;
      modules = darwinModulesFor id host;
    }
  ) darwinHosts;

  flake.deploy = {
    inherit sshUser;
    user = "root";
    autoRollback = false;
    nodes = lib.mapAttrs (
      id: host:
      let
        configuration = configurationFor id host;
        inherit (inputs.deploy-rs.lib.${host.SYSTEM.platform}) activate;
      in
      {
        hostname = host.FQDN;
        sshOpts = sshOptionsFor host;
        remoteBuild = isDarwin host;
        profiles.system.path =
          if isDarwin host then activate.darwin configuration else activate.nixos configuration;
      }
    ) hosts;
  };

  # auto-deployed by nixbot
  flake.herculesCI = _: {
    onPush.default.outputs.effects = lib.mapAttrs deployEffect hosts;
  };

  # makes PRs build every host before merging
  flake.checks = lib.zipAttrsWith (_: lib.mergeAttrsList) (
    lib.mapAttrsToList (id: host: {
      ${host.SYSTEM.platform}.${id} = (configurationFor id host).config.system.build.toplevel;
    }) hosts
  );
}
