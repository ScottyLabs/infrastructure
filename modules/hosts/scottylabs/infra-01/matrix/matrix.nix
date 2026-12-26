{
  flake.dns.org.doggylabs = {
    HOST = "scottylabs-infra-01";
    STATE = "matrix";
    COMMENT = "Matrix homeserver (Synapse)";
    PROBE.path = "/.well-known/matrix/client";

    matrix = {
      HOST = "scottylabs-infra-01";
      PROXY.port = 8008;
      PROBE.path = "/_matrix/client/versions";
      STATE = "matrix";
      COMMENT = "Matrix homeserver (Synapse)";
    };
  };

  flake.modules.nixos.scottylabs-infra-01 =
    { lib, ... }:

    {
      # Give Synapse both bridge registration groups
      systemd.services.matrix-synapse.serviceConfig.SupplementaryGroups = lib.mkForce [
        "mautrix-discord"
        "mautrix-slack-registration"
      ];
    };
}
