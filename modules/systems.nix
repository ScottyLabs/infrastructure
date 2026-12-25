{
  config,
  data,
  inputs,
  lib,
  ...
}:
let
  nixos = config.flake.modules.nixos;
  darwin = config.flake.modules.darwin;

  allHosts = lib.concatMapAttrs (
    org:
    lib.mapAttrs' (
      name: host:
      lib.nameValuePair "${org}-${name}" (
        host
        // {
          inherit org name;
          fqdn = "${name}.${host.domain}";
        }
      )
    )
  ) data.hosts;

  isDarwin = host: lib.hasSuffix "-darwin" host.system;
  nixosHosts = lib.filterAttrs (_: host: !isDarwin host) allHosts;
  darwinHosts = lib.filterAttrs (_: isDarwin) allHosts;

  specialArgs = { inherit inputs; };

  identity = host: {
    networking.hostName = host.name;
    scottylabs.organization = host.org;
    scottylabs.domain = host.domain;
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
    config:
    lib.optionals (config.scottylabs.bastion != null) [
      "-J"
      "${sshUser}@${config.scottylabs.bastion}"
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
    lib.concatLines (lib.mapAttrsToList (_: host: "${host.fqdn} ${lib.fileContents host.ssh}") allHosts)
  );

  # copies a host's system to it and switches to it
  deployEffect =
    id: host:
    let
      inherit (configurationFor id host) config;
      inherit (config.system.build) toplevel;
      ssh = {
        destination = "${sshUser}@${host.fqdn}";
        sshOptions = lib.concatStringsSep " " (sshOptionsFor config);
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
          ]) (lib.attrNames (removeAttrs allHosts [ id ]))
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
      inherit (host) system;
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
        inherit (inputs.deploy-rs.lib.${host.system}) activate;
      in
      {
        hostname = host.fqdn;
        sshOpts = sshOptionsFor configuration.config;
        remoteBuild = isDarwin host;
        profiles.system.path =
          if isDarwin host then activate.darwin configuration else activate.nixos configuration;
      }
    ) allHosts;
  };

  # auto-deployed by nixbot
  flake.herculesCI = _: {
    onPush.default.outputs.effects = lib.mapAttrs deployEffect allHosts;
  };

  # makes PRs build every host before merging
  flake.checks = lib.zipAttrsWith (_: lib.mergeAttrsList) (
    lib.mapAttrsToList (id: host: {
      ${host.system}.${id} = (configurationFor id host).config.system.build.toplevel;
    }) allHosts
  );
}
