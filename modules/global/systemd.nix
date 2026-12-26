{ grafana, ... }:
let
  byService =
    expr:
    "topk(10, label_replace(${expr}, \"service\", \"$1\", \"id\", \"/system[.]slice/(.+)[.]service\"))";
  services = "id=~\"/system[.]slice/[^/]+[.]service\"";
in
{
  flake.modules.nixos.global.services.prometheus.exporters.node = {
    enabledCollectors = [ "systemd" ];
    extraFlags = [
      "--collector.systemd.enable-restarts-metrics"
      "--collector.systemd.enable-start-time-metrics"
      "--collector.systemd.enable-task-metrics"
    ];
  };

  scottylabs.observability = {
    dashboards = [
      {
        folder = "infra";
        name = "service-health";
        source = grafana.dashboard {
          title = "Service health";
          uid = "infra-service-health";
          panels = [
            (grafana.stat {
              title = "Failed units (total)";
              pos = {
                h = 6;
                w = 6;
                x = 0;
                y = 0;
              };
              targets = [
                (grafana.target { expr = "sum(node_systemd_unit_state{state=\"failed\"} == 1) or vector(0)"; })
              ];
              defaults = {
                unit = "short";
                thresholds = {
                  mode = "absolute";
                  steps = [
                    {
                      color = "green";
                      value = null;
                    }
                    {
                      color = "red";
                      value = 1;
                    }
                  ];
                };
              };
            })
            (grafana.stat {
              title = "Active units (total)";
              pos = {
                h = 6;
                w = 6;
                x = 6;
                y = 0;
              };
              targets = [ (grafana.target { expr = "sum(node_systemd_unit_state{state=\"active\"} == 1)"; }) ];
              defaults.unit = "short";
            })
            (grafana.table {
              title = "Currently failed units";
              pos = {
                h = 10;
                w = 12;
                x = 12;
                y = 0;
              };
              targets = [
                (grafana.target {
                  expr = "node_systemd_unit_state{state=\"failed\"} == 1";
                  format = "table";
                  instant = true;
                })
              ];
              transformations = [
                {
                  id = "organize";
                  options.excludeByName = {
                    "__name__" = true;
                    Time = true;
                    Value = true;
                    state = true;
                    job = true;
                  };
                }
              ];
            })
            (grafana.timeseries {
              title = "Failed units over time";
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 6;
              };
              targets = [
                (grafana.target {
                  expr = "sum by (instance) (node_systemd_unit_state{state=\"failed\"} == 1) or on() (vector(0))";
                  legend = "{{instance}}";
                })
              ];
              defaults = {
                unit = "short";
                min = 0;
              };
            })
            (grafana.table {
              title = "Most recently started units (top 20)";
              pos = {
                h = 12;
                w = 24;
                x = 0;
                y = 14;
              };
              targets = [
                (grafana.target {
                  expr = "topk(20, node_systemd_unit_start_time_seconds * on(instance, name) group_left node_systemd_unit_state{state=\"active\"})";
                  format = "table";
                  instant = true;
                })
              ];
              transformations = [
                {
                  id = "organize";
                  options.excludeByName = {
                    "__name__" = true;
                    Time = true;
                    job = true;
                    state = true;
                  };
                }
                {
                  id = "convertFieldType";
                  options.conversions = [
                    {
                      destinationType = "time";
                      targetField = "Value";
                    }
                  ];
                }
                {
                  id = "renameByRegex";
                  options = {
                    regex = "Value";
                    renamePattern = "Started";
                  };
                }
              ];
            })
            (grafana.timeseries {
              title = "CPU by service (top 10)";
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 26;
              };
              targets = [
                (grafana.target {
                  expr = byService "rate(container_cpu_usage_seconds_total{${services},cpu=\"total\"}[5m])";
                  legend = "{{service}} on {{instance}}";
                })
              ];
              defaults.unit = "short";
            })
            (grafana.timeseries {
              title = "Memory by service (top 10)";
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 26;
              };
              targets = [
                (grafana.target {
                  expr = byService "container_memory_working_set_bytes{${services}}";
                  legend = "{{service}} on {{instance}}";
                })
              ];
              defaults.unit = "bytes";
            })
            (grafana.timeseries {
              title = "Errors in logs by service (top 10)";
              datasource = grafana.lokiDs;
              pos = {
                h = 8;
                w = 12;
                x = 0;
                y = 34;
              };
              targets = [
                (grafana.target {
                  expr = "topk(10, sum by (unit, host) (count_over_time({job=\"systemd-journal\", level=~\"emerg|alert|crit|error\"}[5m])))";
                  legend = "{{unit}} on {{host}}";
                })
              ];
              defaults.unit = "short";
            })
            (grafana.timeseries {
              title = "Logs and traces that couldn't be sent";
              pos = {
                h = 8;
                w = 12;
                x = 12;
                y = 34;
              };
              targets = [
                (grafana.target {
                  expr = "sum by (instance) (rate(loki_write_dropped_entries_total[5m]))";
                  legend = "Alloy logs on {{instance}}";
                })
                (grafana.target {
                  expr = "sum by (instance) (rate(otelcol_exporter_send_failed_log_records[5m]))";
                  legend = "Collector logs on {{instance}}";
                })
                (grafana.target {
                  expr = "sum by (instance) (rate(otelcol_exporter_send_failed_spans[5m]))";
                  legend = "Collector traces on {{instance}}";
                })
              ];
              defaults = {
                unit = "short";
                min = 0;
              };
            })
          ];
        };
      }
    ];
    alerts.rules = [
      {
        name = "service-flapping";
        source = grafana.thresholdAlert {
          name = "services";
          uid = "infra-service-flapping";
          title = "Service flapping (>3 restarts in 1h)";
          expr = "increase(node_systemd_service_restart_total[1h])";
          threshold = 3;
          op = "gt";
          severity = "warning";
          summary = "{{ $labels.name }} on {{ $labels.instance }} has restarted {{ $values.A.Value }} times in the last hour";
          duration = "5m";
          from = 3600;
        };
      }
    ];
  };
}
