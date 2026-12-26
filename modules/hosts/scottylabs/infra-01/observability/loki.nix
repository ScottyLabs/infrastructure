{ config, telemetry, ... }:
let
  inherit (config.flake.dns.org.scottylabs) s3;
  bucket = "loki-chunks";
  retention = "${toString (telemetry.logRetentionDays * 24)}h";
in
{
  flake.dns.org.scottylabs.infra-01.METRICS.loki.port = telemetry.lokiPort;

  flake.modules.nixos.scottylabs-infra-01 = {
    scottylabs.backup.garage.${bucket}.enable = false;

    services.loki = {
      enable = true;
      configuration = {
        auth_enabled = false;

        server = {
          http_listen_port = telemetry.lokiPort;
          grpc_listen_port = 9095;
        };

        common = {
          instance_addr = "127.0.0.1";
          path_prefix = "/var/lib/loki";
          replication_factor = 1;
          ring.kvstore.store = "inmemory";
        };

        schema_config.configs = [
          {
            from = "2026-01-01";
            store = "tsdb";
            object_store = "s3";
            schema = "v13";
            index = {
              prefix = "index_";
              period = "24h";
            };
          }
        ];

        storage_config = {
          tsdb_shipper = {
            active_index_directory = "/var/lib/loki/tsdb-active";
            cache_location = "/var/lib/loki/tsdb-cache";
          };
          aws = {
            endpoint = "http://${s3.PROXY.address}";
            bucketnames = bucket;
            region = "us-east-1";
            access_key_id = "\${LOKI_S3_ACCESS_KEY_ID}";
            secret_access_key = "\${LOKI_S3_SECRET_ACCESS_KEY}";
            s3forcepathstyle = true;
            insecure = true;
          };
        };

        compactor = {
          working_directory = "/var/lib/loki/compactor";
          retention_enabled = true;
          retention_delete_delay = "2h";
          delete_request_store = "s3";
        };

        limits_config = {
          retention_period = retention;
          max_query_length = retention;
          reject_old_samples = true;
          reject_old_samples_max_age = telemetry.logMaxAge;
          ingestion_rate_mb = 16;
          ingestion_burst_size_mb = 32;
          allow_structured_metadata = true;
        };

        analytics.reporting_enabled = false;
      };

      extraFlags = [ "-config.expand-env=true" ];
    };
  };
}
