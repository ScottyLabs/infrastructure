{ lib, telemetry, ... }:
let
  metricsPort = 8888;
in
{
  dns.node =
    { config, ... }:
    {
      config.METRICS = lib.mkIf (config.SYSTEM != null && !config.SYSTEM.isDarwin) {
        otel-collector.port = metricsPort;
      };
    };

  flake.modules.nixos.global =
    { pkgs, ... }:

    let
      collectorConfig = pkgs.writeText "otel-collector.yaml" (
        builtins.toJSON {
          receivers.otlp.protocols = {
            grpc.endpoint = "127.0.0.1:4317";
            http.endpoint = "127.0.0.1:4318";
          };

          processors = {
            memory_limiter = {
              check_interval = "1s";
              limit_percentage = 75;
              spike_limit_percentage = 25;
            };
            batch = { };
          };

          exporters = {
            "otlphttp/tempo" = {
              endpoint = "http://${telemetry.host}:${toString telemetry.otlpPort}";
              tls.insecure = true;
            };
            "otlphttp/loki" = {
              endpoint = "http://${telemetry.host}:${toString telemetry.lokiPort}/otlp";
              tls.insecure = true;
            };
          };

          service.telemetry.metrics.readers = [
            {
              pull.exporter.prometheus = {
                # Only allowed over Tailscale
                host = "0.0.0.0";
                port = metricsPort;
                without_scope_info = true;
                without_type_suffix = true;
                without_units = true;
              };
            }
          ];

          service.pipelines = {
            traces = {
              receivers = [ "otlp" ];
              processors = [
                "memory_limiter"
                "batch"
              ];
              exporters = [ "otlphttp/tempo" ];
            };
            logs = {
              receivers = [ "otlp" ];
              processors = [
                "memory_limiter"
                "batch"
              ];
              exporters = [ "otlphttp/loki" ];
            };
          };
        }
      );
    in
    {
      services.opentelemetry-collector = {
        enable = true;
        configFile = collectorConfig;
      };
    };
}
