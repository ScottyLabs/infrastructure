{ config, ... }:
{
  # Campus Cloud VM (dept:scottylabs)
  flake.dns.org.scottylabs.infra-01 = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "scottylabs";
    };
    A = "128.2.25.63";
    # cloudflared tunnel create infra-01
    TUNNEL = {
      id = "9fe5c8ba-e130-4a52-9f9f-511ddbb4c91d";
      originServerName = config.flake.dns.org.scottylabs.idp.FQDN;
    };
    CACHE = "infra-01.scottylabs.org-2:FiULgjbM56V/eQiTN64Tgq8L/K5ZMIuRLm01KgYvlA4=";
    METRICS.postgres.port = 9187;
    SECRETS = {
      darwin-builder-ssh-key = { };
      restic = { };
      garage-backup = { };
      # Keep out of OpenBao, which stores its data in this host's PostgreSQL
      pgbackrest = {
        owner = "postgres";
        group = "postgres";
        mode = "0440";
      };
    };
  };

  flake.modules.nixos.scottylabs-infra-01 = {
    imports = with config.flake.modules.nixos; [
      campus-cloud
      darwin-builder
      forgejo
      garage
      postgresql
    ];

    system.stateVersion = "25.11";
  };
}
