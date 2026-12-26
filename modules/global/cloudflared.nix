{ grafana, lib, ... }:
let
  metricsPort = 20241;
in
{
  dns.node =
    { config, ... }:
    {
      options.TUNNEL = lib.mkOption {
        default = null;
        description = "Cloudflare Tunnel for the host's public ingress";
        type = lib.types.nullOr (
          lib.types.submodule {
            options = {
              id = lib.mkOption {
                type = lib.types.str;
                description = "Tunnel ID";
              };
              originServerName = lib.mkOption {
                type = lib.types.str;
                description = "SNI presented to the local Caddy origin";
              };
            };
          }
        );
      };

      config = lib.mkIf (config.TUNNEL != null) {
        METRICS.cloudflared.port = metricsPort;
        SECRETS.cloudflared-tunnel.restartUnits = [ "cloudflared-tunnel-${config.TUNNEL.id}.service" ];
      };
    };

  flake.modules.nixos.global =
    { config, host, ... }:
    let
      tunnel = host.TUNNEL;
    in
    lib.mkIf (tunnel != null) {
      services.cloudflared = {
        enable = true;
        tunnels.${tunnel.id} = {
          # Handed to cloudflared via systemd LoadCredential
          credentialsFile = config.sops.secrets.cloudflared-tunnel.path;
          # Catch-all to the local Caddy which owns per-vhost routing
          default = "https://127.0.0.1:443";
          originRequest = { inherit (tunnel) originServerName; };
        };
      };

      # Only allowed over Tailscale
      systemd.services."cloudflared-tunnel-${tunnel.id}".environment.TUNNEL_METRICS =
        "0.0.0.0:${toString metricsPort}";
    };

  scottylabs.observability = {
    dashboards = [
      {
        folder = "infra";
        name = "cloudflared";
        source = grafana.dashboard {
          title = "Cloudflare Tunnel";
          uid = "infra-cloudflared";
          from = "now-6h";
          panels = grafana.grid [
            (grafana.stat {
              title = "Connections to Cloudflare";
              pos = {
                w = 6;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "cloudflared_tunnel_ha_connections";
                  legend = "{{instance}}";
                })
              ];
              defaults = {
                unit = "short";
                # cloudflared keeps four
                thresholds = grafana.thresholds [
                  {
                    color = "red";
                    value = null;
                  }
                  {
                    color = "yellow";
                    value = 1;
                  }
                  {
                    color = "green";
                    value = 4;
                  }
                ];
              };
            })
            (grafana.timeseries {
              title = "Request rate by host";
              pos = {
                w = 18;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "rate(cloudflared_tunnel_total_requests[5m])";
                  legend = "{{instance}}";
                })
              ];
              defaults.unit = "reqps";
            })
            (grafana.timeseries {
              title = "Failed to reach Caddy";
              pos = {
                w = 12;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "rate(cloudflared_tunnel_request_errors[5m])";
                  legend = "{{instance}}";
                })
              ];
              defaults = {
                unit = "reqps";
                min = 0;
              };
            })
            (grafana.timeseries {
              title = "Responses by status code";
              pos = {
                w = 12;
                h = 8;
              };
              targets = [
                (grafana.target {
                  expr = "sum by (status_code) (rate(cloudflared_tunnel_response_by_code[5m]))";
                  legend = "{{status_code}}";
                })
              ];
              defaults.unit = "reqps";
            })
          ];
        };
      }
    ];
    alerts.rules = [
      {
        name = "tunnel-disconnected";
        source = grafana.thresholdAlert {
          name = "cloudflared";
          uid = "infra-tunnel-disconnected";
          title = "Cloudflare Tunnel disconnected";
          expr = "cloudflared_tunnel_ha_connections";
          threshold = 1;
          op = "lt";
          severity = "critical";
          summary = "{{ $labels.instance }} has no connections to Cloudflare, so its public sites are down";
          duration = "2m";
          noData = "OK";
        };
      }
    ];
  };
}
