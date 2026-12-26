{ config, telemetry, ... }:
let
  inherit (config.flake.dns.org.scottylabs) s3;
  port = 3200;
  bucket = "tempo-traces";
in
{
  flake.dns.org.scottylabs.infra-01.METRICS.tempo = { inherit port; };

  flake.modules.nixos.scottylabs-infra-01 =
    { lib, ... }:

    {
      scottylabs.backup.garage.${bucket}.enable = false;

      services.tempo = {
        enable = true;
        settings = {
          server = {
            http_listen_port = port;
            grpc_listen_port = 9096;
          };

          distributor.receivers.otlp.protocols = {
            grpc.endpoint = "0.0.0.0:4327";
            http.endpoint = "0.0.0.0:${toString telemetry.otlpPort}";
          };

          storage.trace = {
            backend = "s3";
            s3 = {
              endpoint = s3.PROXY.address;
              inherit bucket;
              forcepathstyle = true;
              insecure = true;
              access_key = "\${TEMPO_S3_ACCESS_KEY}";
              secret_key = "\${TEMPO_S3_SECRET_KEY}";
            };
            wal.path = "/var/lib/tempo/wal";
            local.path = "/var/lib/tempo/blocks";
          };

          live_store = {
            wal.path = "/var/lib/tempo/live-store/traces";
            shutdown_marker_dir = "/var/lib/tempo/live-store/shutdown-marker";
          };

          backend_scheduler.local_work_path = "/var/lib/tempo/backend-scheduler";

          overrides.defaults.compaction.block_retention = "336h";

          usage_report.reporting_enabled = false;
        };

        extraFlags = [ "-config.expand-env=true" ];
      };

      users.users.tempo = {
        isSystemUser = true;
        group = "tempo";
      };
      users.groups.tempo = { };

      systemd.services.tempo = {
        after = [
          "network-online.target"
          "caddy.service"
          "garage.service"
        ];
        wants = [
          "network-online.target"
          "caddy.service"
          "garage.service"
        ];

        # Keep retrying if the S3 backend is not reachable yet at boot
        startLimitIntervalSec = 0;

        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = lib.mkForce "tempo";
          Group = lib.mkForce "tempo";
          Restart = lib.mkForce "always";
          RestartSec = "10s";
        };
      };
    };
}
