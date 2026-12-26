{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) assets garage s3;
in
{
  flake.modules.nixos.garage =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      cfg = config.scottylabs.garage;
    in
    {
      options.scottylabs.garage.domain = lib.mkOption {
        type = lib.types.str;
        description = "Domain name for the S3 API endpoint";
      };

      config = {
        services.garage = {
          enable = true;
          package = pkgs.garage_3;

          # GARAGE_RPC_SECRET and GARAGE_ADMIN_TOKEN
          environmentFile = config.sops.secrets.garage.path;

          settings = {
            replication_factor = 1;

            rpc_bind_addr = "[::]:3901";

            s3_api = {
              s3_region = "us-east-1";
              api_bind_addr = "[::]:${toString s3.PROXY.port}";
            };

            # Public reads for PutBucketWebsite buckets
            s3_web = {
              bind_addr = "[::]:${toString assets.PROXY.port}";
              # Empty root_domain matches buckets by full Host header against their globalAlias
              root_domain = "";
            };

            admin = {
              api_bind_addr = "[::]:${toString garage.PROXY.port}";
            };
          };
        };

        # Keep out of btrbk snapshots
        disko.devices.disk.main.content.partitions.root.content.subvolumes."@garage" = {
          mountpoint = "/var/lib/private/garage";
          mountOptions = [
            "compress=zstd"
            "noatime"
          ];
        };

        services.caddy.virtualHosts.${cfg.domain}.extraConfig = ''
          request_body {
            max_size 100MB
          }
        '';
      };
    };
}
