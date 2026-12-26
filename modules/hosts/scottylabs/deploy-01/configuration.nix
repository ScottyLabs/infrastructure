{ config, ... }:
{
  # Campus Cloud VM (dept:scottylabs)
  flake.dns.org.scottylabs.deploy-01 = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "scottylabs";
    };
    A = "128.2.25.68";
    # cloudflared tunnel create deploy-01
    TUNNEL = {
      id = "1ce95b80-2f68-4136-b3ac-b7e2eab6b4ef";
      originServerName = config.flake.dns.org.scottylabs.kennel.FQDN;
    };
    CACHE = "deploy-01.scottylabs.org-1:TtFRYjsx76lUXkCDvobNkTFZGOeLZFKTzdKX9oyiCcY=";
    METRICS.postgres.port = 9187;
    SECRETS = {
      restic = { };
      garage-backup = { };
      pgbackrest = {
        owner = "postgres";
        group = "postgres";
        mode = "0440";
      };
    };
  };

  flake.modules.nixos.scottylabs-deploy-01 = {
    imports = with config.flake.modules.nixos; [
      campus-cloud
      garage
      postgresql
    ];

    system.stateVersion = "25.11";
  };
}
