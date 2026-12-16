{
  flake.modules.nixos.scottylabs-infra-01-matrix =
    { config, ... }:

    {
      sops.secrets.matrix-registration = {
        restartUnits = [ "matrix-synapse.service" ];
        owner = "matrix-synapse";
        mode = "0400";
      };

      sops.secrets.double-puppet = {
        restartUnits = [ "matrix-synapse.service" ];
        owner = "matrix-synapse";
        mode = "0400";
      };

      sops.secrets.double-puppet-env = {
        restartUnits = [ "mautrix-discord.service" ];
        owner = "mautrix-discord";
        mode = "0400";
      };

      sops.secrets.double-puppet-env-slack = {
        restartUnits = [ "mautrix-slack.service" ];
        key = "double-puppet-env";
        owner = "mautrix-slack";
        mode = "0400";
      };

      sops.secrets.bridge-identity = {
        restartUnits = [
          "mautrix-discord.service"
          "mautrix-slack.service"
        ];
        mode = "0400";
      };

      scottylabs.matrix = {
        enable = true;
        domain = "doggylabs.org";

        synapse = {
          registrationSecretFile = config.sops.secrets.matrix-registration.path;
          extraConfigFile = config.sops.secrets.double-puppet.path;
        };

        bridges.discord = {
          enable = true;
          environmentFile = config.sops.secrets.double-puppet-env.path;
          relayLoginId = "@reconciler:doggylabs.org";
          adminUsers = [
            "@ap-1:matrix.org"
            "@reconciler:doggylabs.org"
            "@thesuperrl:matrix.org"
          ];
        };

        bridgeIdentity = {
          enable = true;
          environmentFile = config.sops.secrets.bridge-identity.path;
        };

        bridges.slack = {
          enable = true;
          environmentFile = config.sops.secrets.double-puppet-env-slack.path;
          # Relay login ID in the double-puppet-env secret as SLACK_RELAY_LOGIN_ID
          relay.enable = true;
          adminUsers = [
            "@ap-1:matrix.org"
            "@reconciler:doggylabs.org"
            "@thesuperrl:matrix.org"
          ];
        };
      };
    };
}
