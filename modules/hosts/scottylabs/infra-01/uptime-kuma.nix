{ config, grafana, ... }:
let
  inherit (config.flake.dns.org.scottylabs) uptime;
in
{
  flake.dns.org.scottylabs.uptime = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 3001;
      anubis = true;
    };
    STATE = "observability";
    COMMENT = "Uptime Kuma public status page";
    PROBE.status = 302;
    METRICS.uptime-kuma.basic_auth = {
      username = "prometheus";
      password_file = "/run/credentials/prometheus.service/uptimekuma";
    };
  };

  flake.modules.nixos.scottylabs-infra-01 =
    { config, ... }:

    {
      services.uptime-kuma = {
        enable = true;
        settings = {
          HOST = "127.0.0.1";
          PORT = toString uptime.PROXY.port;
        };
      };

      services.caddy.virtualHosts.${uptime.FQDN}.extraConfig = ''
        redir / /status/scottylabs
      '';

      scottylabs.backup.sqlite.uptime-kuma = "${config.services.uptime-kuma.settings.DATA_DIR}kuma.db";

      systemd.services.prometheus.vault.infraSecrets.uptimekuma = {
        path = "uptime-kuma-metrics";
        key = "API_KEY";
      };
    };

  scottylabs.observability.alerts.rules = [
    {
      name = "uptime-kuma-monitor-down";
      source = grafana.promAlert {
        name = "uptime-kuma";
        uid = "infra-uptime-kuma-monitor-down";
        title = "Uptime Kuma monitor down";
        expr = "monitor_status == bool 0";
        severity = "critical";
        summary = "{{ $labels.monitor_name }} appears down";
        duration = "5m";
        annotations = {
          description = ''
            Prometheus reports monitor_status == 0 for this Uptime Kuma target
            name={{ $labels.monitor_name }}, type={{ $labels.monitor_type }}.
            URL or host details are in dashboard labels monitor_url/monitor_hostname.
          '';
        };
      };
    }
  ];
}
