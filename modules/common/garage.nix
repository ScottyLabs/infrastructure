{ data, ... }:
{
  flake.modules.nixos.server =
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
      options.scottylabs.garage = {
        enable = lib.mkEnableOption "Garage S3-compatible object storage";

        environmentFile = lib.mkOption {
          type = lib.types.path;
          description = ''
            Path to environment file containing:
            - GARAGE_RPC_SECRET=<32-byte hex string>
            - GARAGE_ADMIN_TOKEN=<admin bearer token>
          '';
        };

        domain = lib.mkOption {
          type = lib.types.str;
          default = "s3.scottylabs.org";
          description = "Domain name for the S3 API endpoint";
        };
      };

      config = lib.mkIf cfg.enable {
        services.garage = {
          enable = true;
          package = pkgs.garage_3;

          inherit (cfg) environmentFile;

          settings = {
            replication_factor = 1;

            rpc_bind_addr = "[::]:${toString data.ports.garage.rpc}";

            s3_api = {
              s3_region = "us-east-1";
              api_bind_addr = "[::]:${toString data.ports.garage.s3}";
            };

            # Public reads for PutBucketWebsite buckets
            s3_web = {
              bind_addr = "[::]:${toString data.ports.garage.web}";
              # Empty root_domain matches buckets by full Host header against their globalAlias
              root_domain = "";
            };

            admin = {
              api_bind_addr = "[::]:${toString data.ports.garage.admin}";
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

        services.caddy = {
          enable = true;
          virtualHosts.${cfg.domain}.extraConfig = ''
            request_body {
              max_size 100MB
            }
            reverse_proxy localhost:${toString data.ports.garage.s3}
          '';
        };
      };
    };
}
