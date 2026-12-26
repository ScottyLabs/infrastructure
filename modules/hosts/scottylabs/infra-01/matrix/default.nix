{ config, lib, ... }:
let
  inherit (config.flake.dns.org) doggylabs;
in
{
  _module.args.bridgePermissions = {
    "*" = "user";
    ${doggylabs.FQDN} = "user";
  }
  // lib.genAttrs [
    "@ap-1:matrix.org"
    "@reconciler:doggylabs.org"
    "@thesuperrl:matrix.org"
  ] (_: "admin");

  flake.dns.org.doggylabs.matrix.SECRETS = {
    matrix-registration = {
      owner = "matrix-synapse";
      restartUnits = [ "matrix-synapse.service" ];
    };
    double-puppet = {
      owner = "matrix-synapse";
      restartUnits = [ "matrix-synapse.service" ];
    };
    double-puppet-env = {
      owner = "mautrix-discord";
      restartUnits = [ "mautrix-discord.service" ];
    };
    double-puppet-env-slack = {
      key = "double-puppet-env";
      owner = "mautrix-slack";
      restartUnits = [ "mautrix-slack.service" ];
    };
    # Keycloak service account from governance
    bridge-identity.restartUnits = [
      "mautrix-discord.service"
      "mautrix-slack.service"
    ];
  };
}
