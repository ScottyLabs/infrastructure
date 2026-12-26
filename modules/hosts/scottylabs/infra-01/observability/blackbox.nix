{
  config,
  grafana,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;
  inherit (config.dns) hosts;
  inherit (config.flake.dns.org.scottylabs) kennel;

  port = 9115;
  # Serves Kennel's custom domains to Prometheus
  domainsPort = 2021;
  sites = lib.filter (node: node.PROBE != null) config.dns.nodes;

  target =
    {
      FQDN,
      PROBE,
      SPECTRUM,
      ...
    }:
    if PROBE.banner == null then
      "https://${FQDN}${PROBE.path}"
    else
      "${FQDN}:${toString SPECTRUM.port}";

  http = valid_status_codes: {
    prober = "http";
    http = {
      inherit valid_status_codes;
      follow_redirects = false;
      fail_if_not_ssl = true;
      preferred_ip_protocol = "ip4";
    };
  };

  history =
    title: job: h:
    grafana.panel "state-timeline" {
      inherit title;
      pos = {
        w = 24;
        inherit h;
      };
      targets = [
        (grafana.target {
          expr = "probe_success{job=\"${job}\"}";
          legend = "{{instance}}";
        })
      ];
      options.showValue = "never";
      defaults.mappings = [
        {
          type = "value";
          options = {
            "0" = {
              text = "down";
              color = "red";
            };
            "1" = {
              text = "up";
              color = "green";
            };
          };
        }
      ];
    };

  responseTime =
    title: job:
    grafana.timeseries {
      inherit title;
      pos = {
        w = 12;
        h = 10;
      };
      targets = [
        (grafana.target {
          expr = "probe_duration_seconds{job=\"${job}\"}";
          legend = "{{instance}}";
        })
      ];
      defaults.unit = "s";
    };

  module =
    { PROBE, ... }:
    if PROBE.banner == null then
      http [ PROBE.status ]
    else
      {
        prober = "tcp";
        tcp = {
          query_response = [ { expect = PROBE.banner; } ];
          preferred_ip_protocol = "ip4";
        };
      };
in
{
  dns.node =
    { config, ... }:
    {
      options.PROBE = mkOption {
        default = null;
        description = "Check of the public address";
        type = types.nullOr (
          types.submodule {
            options = {
              path = mkOption {
                type = types.str;
                default = "/";
                description = "Page to request";
              };
              status = mkOption {
                type = types.int;
                default = 200;
                description = "Expected HTTP status";
              };
              banner = mkOption {
                type = types.nullOr types.str;
                default = null;
                description = "Regex for the first line that a TCP service sends";
              };
            };
          }
        );
      };

      config.PROBE = lib.mkIf (config.PROXY != null) { };
    };

  flake.dns.org.scottylabs.infra-01.METRICS.blackbox = { inherit port; };

  flake.modules.nixos.scottylabs-deploy-01 =
    { config, ... }:
    let
      file = config.services.kennel.customDomainsFile;
    in
    {
      services.caddy.globalConfig = ''
        servers :${toString domainsPort} {
          name custom-domains
        }
      '';

      # Only allowed over Tailscale
      services.caddy.extraConfig = ''
        http://:${toString domainsPort} {
          root ${dirOf file}
          header Content-Type application/json
          templates {
            mime application/json
          }
          respond `[{"targets": {{ readFile "${baseNameOf file}" | trim | splitList "\n" | compact | toJson }}}]`
        }
      '';
    };

  flake.modules.nixos.scottylabs-infra-01 =
    { pkgs, ... }:

    {
      services.prometheus = {
        exporters.blackbox = {
          enable = true;
          inherit port;
          listenAddress = "127.0.0.1";
          configFile = (pkgs.formats.yaml { }).generate "blackbox.yml" {
            modules = lib.listToAttrs (map (site: lib.nameValuePair site.FQDN (module site)) sites) // {
              kennel = http (lib.range 200 399);
            };
          };
        };

        scrapeConfigs = [
          {
            job_name = "sites";
            scrape_interval = "1m";
            metrics_path = "/probe";
            static_configs = map (site: {
              targets = [ "127.0.0.1:${toString port}" ];
              labels = {
                __param_module = site.FQDN;
                __param_target = target site;
                instance = site.FQDN;
              };
            }) sites;
          }
          {
            job_name = "kennel-sites";
            scrape_interval = "1m";
            metrics_path = "/probe";
            params.module = [ "kennel" ];
            http_sd_configs = [
              {
                url = "http://${hosts.${kennel.HOST}.SYSTEM.name}:${toString domainsPort}";
                refresh_interval = "1m";
              }
            ];
            relabel_configs = [
              {
                source_labels = [ "__address__" ];
                target_label = "__param_target";
                replacement = "https://$1";
              }
              {
                source_labels = [ "__address__" ];
                target_label = "instance";
              }
              {
                target_label = "__address__";
                replacement = "127.0.0.1:${toString port}";
              }
            ];
          }
        ];
      };
    };

  scottylabs.observability = {
    dashboards = [
      {
        folder = "infra";
        name = "sites";
        source = grafana.dashboard {
          title = "Sites";
          uid = "infra-sites";
          from = "now-24h";
          panels = grafana.grid [
            (grafana.stat {
              title = "Sites down";
              pos = {
                w = 6;
                h = 6;
              };
              targets = [ (grafana.target { expr = "count(probe_success == 0) or vector(0)"; }) ];
              defaults = {
                unit = "short";
                thresholds = grafana.thresholds [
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
            })
            (grafana.stat {
              title = "Next certificate to expire";
              pos = {
                w = 6;
                h = 6;
              };
              targets = [
                (grafana.target { expr = "min(probe_ssl_earliest_cert_expiry) - time()"; })
              ];
              defaults = {
                unit = "s";
                thresholds = grafana.thresholds [
                  {
                    color = "red";
                    value = null;
                  }
                  {
                    color = "green";
                    value = 7 * 24 * 60 * 60;
                  }
                ];
              };
            })
            (grafana.table {
              title = "Down now, with the status they returned";
              pos = {
                w = 12;
                h = 6;
              };
              targets = [
                (grafana.target {
                  expr = "probe_http_status_code and on (instance) probe_success == 0";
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
                  };
                }
              ];
            })
            (history "Infrastructure" "sites" 20)
            (history "Kennel apps" "kennel-sites" 16)
            (responseTime "Infrastructure response time" "sites")
            (responseTime "Kennel app response time" "kennel-sites")
            (grafana.table {
              title = "Uptime (30 days)";
              pos = {
                w = 12;
                h = 16;
              };
              targets = [
                (grafana.target {
                  expr = "sort(avg_over_time(probe_success[30d]))";
                  format = "table";
                  instant = true;
                })
              ];
              defaults = {
                unit = "percentunit";
                decimals = 2;
              };
              transformations = [
                {
                  id = "organize";
                  options.excludeByName = {
                    Time = true;
                    job = true;
                  };
                }
              ];
            })
            (grafana.table {
              title = "Certificates";
              pos = {
                w = 12;
                h = 16;
              };
              targets = [
                (grafana.target {
                  expr = "sort(probe_ssl_earliest_cert_expiry * 1000)";
                  format = "table";
                  instant = true;
                })
              ];
              defaults.unit = "dateTimeFromNow";
              transformations = [
                {
                  id = "organize";
                  options.excludeByName = {
                    Time = true;
                    job = true;
                  };
                }
              ];
            })
          ];
        };
      }
    ];
    alerts.rules = [
      {
        name = "site-down";
        source = grafana.promAlert {
          name = "sites";
          uid = "infra-site-down";
          title = "Site down";
          expr = "probe_success == bool 0";
          severity = "critical";
          summary = "{{ $labels.instance }} is down";
          duration = "3m";
        };
      }
      {
        name = "certificate-expiring";
        source = grafana.thresholdAlert {
          name = "sites";
          uid = "infra-certificate-expiring";
          title = "Certificate expiring";
          expr = "probe_ssl_earliest_cert_expiry - time()";
          threshold = 7 * 24 * 60 * 60;
          op = "lt";
          severity = "warning";
          summary = "The certificate for {{ $labels.instance }} expires in {{ $values.A.Value | humanizeDuration }}";
        };
      }
    ];
  };
}
