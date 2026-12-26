{ inputs, ... }:
{
  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      lib,
      ...
    }:

    let
      # Resolves Discord and Slack identity links from Keycloak for mentions
      serviceConfig = {
        EnvironmentFile = lib.mkAfter [ config.sops.secrets.bridge-identity.path ];
        Environment = lib.mkAfter [
          "BRIDGE_IDENTITY_REFRESH_INTERVAL=60s"
          "GOVERNANCE_DATA_PATH=${inputs.governance}/data"
          "GOVERNANCE_DATA_REFRESH_INTERVAL=60s"
        ];
      };
    in
    {
      systemd.services = {
        mautrix-slack = { inherit serviceConfig; };
        mautrix-discord = { inherit serviceConfig; };
      };
    };
}
