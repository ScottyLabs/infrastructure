{
  config,
  inputs,
  lib,
  ...
}:
let
  sshUser = "nix-builder";
  clientKey = lib.fileContents ./nix-builder.pub;
  inherit (config.dns) hosts;
in
{
  # A Mac that builds aarch64-darwin for infra-01 (nixbot)
  flake.modules.darwin.darwin-builder =
    { config, ... }:

    {
      users.knownUsers = [ sshUser ];
      users.users.${sshUser} = {
        uid = 551;
        shell = "/bin/zsh";
        openssh.authorizedKeys.keys = [
          ''command="${config.nix.package}/bin/nix-daemon --stdio",restrict ${clientKey}''
        ];
      };

      # Lets infra-01 copy unsigned build inputs here
      nix.settings.trusted-users = [ sshUser ];

      system.activationScripts.postActivation.text = ''
        if /usr/sbin/dseditgroup -o read com.apple.access_ssh >/dev/null 2>&1; then
          /usr/sbin/dseditgroup -o edit -a ${sshUser} -t user com.apple.access_ssh
        fi
      '';
    };

  # Builds on every darwin host that has the darwin-builder module
  flake.modules.nixos.darwin-builder =
    { config, lib, ... }:

    let
      builders = lib.mapAttrs (id: _: hosts.${id}) (
        lib.filterAttrs (_: system: system.config.users.users ? ${sshUser}) inputs.self.darwinConfigurations
      );
    in
    {
      nix.buildMachines = lib.mapAttrsToList (_: host: {
        hostName = host.FQDN;
        inherit sshUser;
        protocol = "ssh-ng";
        system = "aarch64-darwin";
        supportedFeatures = [
          "benchmark"
          "big-parallel"
          "nixos-test"
        ];
      }) builders;

      programs.ssh = {
        knownHosts = lib.mapAttrs (_: host: {
          hostNames = [ host.FQDN ];
          publicKeyFile = host.SSH;
        }) builders;
        extraConfig = lib.concatMapStrings (host: ''
          Host ${host.FQDN}
            # Don't hold a build slot waiting on a darwin builder
            ConnectTimeout 5
            IdentityFile ${config.sops.secrets.darwin-builder-ssh-key.path}
        '') (lib.attrValues builders);
      };
    };
}
