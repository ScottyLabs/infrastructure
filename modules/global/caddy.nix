{
  config,
  grafana,
  lib,
  ...
}:
let
  inherit (config.dns) zones;
  sites = lib.filter (node: node.PROXY != null) config.dns.nodes;

  # Caddy's own endpoint also serves its admin API
  metricsPort = 2020;
  anubisMetricsPort = PROXY: PROXY.port + 10000;
in
{
  dns.node =
    { config, ... }:
    {
      config.METRICS = lib.mkMerge [
        (lib.mkIf (config.SYSTEM != null && lib.any (site: site.HOST == config.SYSTEM.id) sites) {
          caddy.port = metricsPort;
        })
        (lib.mkIf (config.PROXY != null && config.PROXY.anubis) {
          anubis = {
            port = anubisMetricsPort config.PROXY;
            labels.site = config.FQDN;
          };
        })
      ];

      options.PROXY = lib.mkOption {
        default = null;
        description = "Local HTTP service that Caddy serves at this name";
        type = lib.types.nullOr (
          lib.types.submodule (
            { config, ... }:
            {
              options = {
                port = lib.mkOption {
                  type = lib.types.port;
                  description = "Loopback port of the service";
                };
                anubis = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                  description = "Whether to serve the site through Anubis";
                };
                extraConfig = lib.mkOption {
                  type = lib.types.lines;
                  default = "";
                  description = "Options for the reverse_proxy directive";
                };
                address = lib.mkOption {
                  type = lib.types.str;
                  readOnly = true;
                  default = "127.0.0.1:${toString config.port}";
                  description = "Local address of the service";
                };
              };
            }
          )
        );
      };
    };

  flake.modules.nixos.global =
    {
      config,
      host,
      lib,
      pkgs,
      ...
    }:
    let
      hostSites = lib.filter (site: site.HOST == host.HOST) sites;
      siteConfig =
        { PROXY, ... }:
        if PROXY.anubis then
          { anubis.upstream = "http://${PROXY.address}"; }
        else
          {
            extraConfig =
              if PROXY.extraConfig == "" then
                "reverse_proxy ${PROXY.address}"
              else
                ''
                  reverse_proxy ${PROXY.address} {
                    ${PROXY.extraConfig}
                  }
                '';
          };

      anubisInstance = site: lib.replaceStrings [ "." ] [ "-" ] site;
      anubisSocket = site: config.services.anubis.instances.${anubisInstance site}.settings.BIND;
      anubisSites = lib.filterAttrs (_: site: site.anubis != null) config.services.caddy.virtualHosts;

      # Site addresses without their port, such as headscale.scottylabs.org:8444
      vhosts = lib.unique (
        map (site: lib.head (lib.splitString ":" site)) (lib.attrNames config.services.caddy.virtualHosts)
      );
      outsideCloudflare = lib.filter (
        vhost: !lib.any (zone: lib.hasSuffix ".${zone}" ".${vhost}") (lib.attrNames zones)
      ) vhosts;
    in
    {
      options.services.caddy.virtualHosts = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, config, ... }:
            {
              options.anubis = lib.mkOption {
                type = lib.types.nullOr (
                  lib.types.submodule {
                    options.upstream = lib.mkOption {
                      type = lib.types.str;
                      description = "Address of the service behind Anubis";
                      example = "http://127.0.0.1:3000";
                    };
                  }
                );
                default = null;
                description = "Serves the site through Anubis";
              };

              config.extraConfig = lib.mkMerge [
                ''
                  tls {
                    protocols tls1.3
                  }
                ''
                (lib.mkIf (config.anubis != null) ''
                  # Prevent cloudflared headers from triggering Anubis
                  @cloudflared remote_ip 127.0.0.1/32 ::1/128
                  request_header @cloudflared -Cdn-Loop
                  request_header @cloudflared -Cf-Ray
                  request_header @cloudflared -Cf-Visitor
                  request_header @cloudflared -Cf-Ew-Via

                  reverse_proxy unix/${anubisSocket name} {
                    header_up X-Real-Ip {client_ip}
                  }
                '')
              ];
            }
          )
        );
      };

      options.scottylabs.caddy.dnsChallenge = lib.mkOption {
        type = lib.types.bool;
        default = config.services.caddy.enable && outsideCloudflare == [ ];
        readOnly = true;
        description = "Whether Caddy gets certificates through Cloudflare DNS-01 with the caddy token";
      };

      config = {
        assertions = [
          {
            assertion = outsideCloudflare == [ ] || outsideCloudflare == vhosts;
            message = "Caddy can't get certificates for ${lib.concatStringsSep ", " outsideCloudflare} on a host that also serves Cloudflare zones";
          }
        ];

        services.caddy = {
          enable = lib.mkIf (hostSites != [ ]) true;
          virtualHosts = lib.listToAttrs (
            map (site: lib.nameValuePair site.FQDN (siteConfig site)) hostSites
          );
          package = pkgs.caddy.withPlugins {
            plugins = [
              # for DNS-01 renewal of proxied vhosts
              "github.com/caddy-dns/cloudflare@v0.2.4"
              # for caddy-sso keycloak logins
              "github.com/greenpau/caddy-security@v1.1.62"
            ];
            hash = "sha256-J8DyAZdIEM1aQcdGVYnjYeaTrAdH1WjsU+OXeec1DJI=";
          };
          # Only allowed over Tailscale
          extraConfig = ''
            http://:${toString metricsPort} {
              metrics /metrics
            }
          '';
          globalConfig = lib.mkMerge [
            ''
              metrics {
                per_host
              }

              servers :${toString metricsPort} {
                name metrics
              }

              servers :443 {
                # Kennel adds its routes to srv0
                name srv0
                ${lib.optionalString (host.TUNNEL != null) ''
                  # Real client IP for requests tunneled through Cloudflare
                  trusted_proxies static 127.0.0.1/32 ::1/128
                  client_ip_headers Cf-Connecting-Ip
                ''}
              }
            ''
            # Certificates for domains outside Cloudflare use the default HTTP-01 and TLS-ALPN challenges
            (lib.mkIf config.scottylabs.caddy.dnsChallenge ''
              acme_dns cloudflare {env.CF_DNS_API_TOKEN}
            '')
          ];
        };

        systemd.services = lib.mkIf config.scottylabs.caddy.dnsChallenge {
          caddy.vault.environmentTemplate = ''
            {{ with secret "secret/data/infra/cloudflare-caddy" }}CF_DNS_API_TOKEN={{ .Data.data.TOKEN }}{{ end }}
          '';
        };

        networking.firewall = lib.mkIf (outsideCloudflare != [ ]) {
          allowedTCPPorts = [
            80
            443
          ];
          allowedUDPPorts = [ 443 ];
        };

        services.anubis.instances = lib.mkMerge [
          (lib.mapAttrs' (
            site:
            { anubis, ... }:
            lib.nameValuePair (anubisInstance site) { settings.TARGET = anubis.upstream; }
          ) anubisSites)
          (lib.listToAttrs (
            map (
              { FQDN, PROXY, ... }:
              lib.nameValuePair (anubisInstance FQDN) {
                settings = {
                  METRICS_BIND_NETWORK = "tcp";
                  # Only allowed over Tailscale
                  METRICS_BIND = ":${toString (anubisMetricsPort PROXY)}";
                };
              }
            ) (lib.filter (site: site.PROXY.anubis) hostSites)
          ))
        ];

        # Caddy proxies to Anubis's Unix sockets
        users.users = lib.mkIf (anubisSites != { }) {
          caddy.extraGroups = [ config.users.groups.anubis.name ];
        };
      };
    };

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "anubis";
      source = grafana.dashboard {
        title = "Anubis";
        uid = "infra-anubis";
        from = "now-24h";
        panels = grafana.grid [
          (grafana.timeseries {
            title = "Challenges passed";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "100 * sum by (site) (rate(anubis_challenges_validated[1h])) / (sum by (site) (rate(anubis_challenges_issued[1h])) > 0)";
                legend = "{{site}}";
              })
            ];
            defaults = {
              unit = "percent";
              min = 0;
            };
          })
          (grafana.timeseries {
            title = "Challenges issued";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (site) (rate(anubis_challenges_issued[5m]))";
                legend = "{{site}}";
              })
            ];
            defaults.unit = "reqps";
          })
          (grafana.timeseries {
            title = "Wrong answers";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (site) (rate(anubis_failed_validations[5m]))";
                legend = "{{site}}";
              })
            ];
            defaults.unit = "reqps";
          })
          (grafana.timeseries {
            title = "Requests by decision";
            pos = {
              w = 12;
              h = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (action) (rate(anubis_policy_results[5m]))";
                legend = "{{action}}";
              })
            ];
            defaults.unit = "reqps";
          })
          (grafana.table {
            title = "Rules matched (24h)";
            pos = {
              w = 24;
              h = 10;
            };
            targets = [
              (grafana.target {
                expr = "sort_desc(sum by (site, rule, action) (increase(anubis_policy_results[24h])))";
                format = "table";
                instant = true;
              })
            ];
            transformations = [
              {
                id = "organize";
                options.excludeByName.Time = true;
              }
            ];
          })
        ];
      };
    }
    {
      folder = "infra";
      name = "caddy";
      source = grafana.dashboard {
        title = "Caddy / HTTP traffic";
        uid = "infra-caddy";
        panels = [
          (grafana.stat {
            title = "Total requests/sec";
            pos = {
              h = 6;
              w = 6;
              x = 0;
              y = 0;
            };
            targets = [ (grafana.target { expr = "sum(rate(caddy_http_requests_total[5m]))"; }) ];
            defaults.unit = "reqps";
          })
          (grafana.stat {
            title = "5xx error rate";
            pos = {
              h = 6;
              w = 6;
              x = 6;
              y = 0;
            };
            targets = [
              (grafana.target { expr = "sum(rate(caddy_http_requests_total{code=~\"5..\"}[5m]))"; })
            ];
            defaults = {
              unit = "reqps";
              thresholds = {
                mode = "absolute";
                steps = [
                  {
                    color = "green";
                    value = null;
                  }
                  {
                    color = "yellow";
                    value = 0.01;
                  }
                  {
                    color = "red";
                    value = 0.1;
                  }
                ];
              };
            };
          })
          (grafana.timeseries {
            title = "Request rate by status code";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 0;
            };
            targets = [
              (grafana.target {
                expr = "sum by (code) (rate(caddy_http_requests_total[5m]))";
                legend = "{{code}}";
              })
            ];
            defaults = {
              unit = "reqps";
              custom = {
                stacking = {
                  mode = "normal";
                };
              };
            };
          })
          (grafana.timeseries {
            title = "Request rate by site";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (host) (rate(caddy_http_requests_total[5m]))";
                legend = "{{host}}";
              })
            ];
            defaults.unit = "reqps";
          })
          (grafana.timeseries {
            title = "Response time percentiles (p50/p95/p99)";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "histogram_quantile(0.50, sum by (le) (rate(caddy_http_request_duration_seconds_bucket[5m])))";
                legend = "p50";
              })
              (grafana.target {
                expr = "histogram_quantile(0.95, sum by (le) (rate(caddy_http_request_duration_seconds_bucket[5m])))";
                legend = "p95";
              })
              (grafana.target {
                expr = "histogram_quantile(0.99, sum by (le) (rate(caddy_http_request_duration_seconds_bucket[5m])))";
                legend = "p99";
              })
            ];
            defaults.unit = "s";
          })
          (grafana.timeseries {
            title = "5xx by site";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 16;
            };
            targets = [
              (grafana.target {
                expr = "sum by (host) (rate(caddy_http_requests_total{code=~\"5..\"}[5m]))";
                legend = "{{host}}";
              })
            ];
            defaults.unit = "reqps";
          })
          (grafana.timeseries {
            title = "Requests in flight";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 16;
            };
            targets = [
              (grafana.target {
                expr = "sum by (host) (caddy_http_requests_in_flight)";
                legend = "{{host}}";
              })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "Response time by site (p95)";
            pos = {
              h = 8;
              w = 24;
              x = 0;
              y = 24;
            };
            targets = [
              (grafana.target {
                expr = "histogram_quantile(0.95, sum by (le, host) (rate(caddy_http_request_duration_seconds_bucket[5m])))";
                legend = "{{host}}";
              })
            ];
            defaults.unit = "s";
          })
        ];
      };
    }
  ];
}
