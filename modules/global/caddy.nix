{ data, grafana, ... }:
{
  flake.modules.nixos.caddy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      anubisInstance = site: lib.replaceStrings [ "." ] [ "-" ] site;
      anubisSocket = site: config.services.anubis.instances.${anubisInstance site}.settings.BIND;
      anubisSites = lib.filterAttrs (_: site: site.anubis != null) config.services.caddy.virtualHosts;

      # Site addresses without their port, such as headscale.scottylabs.org:8444
      vhosts = lib.unique (
        map (site: lib.head (lib.splitString ":" site)) (lib.attrNames config.services.caddy.virtualHosts)
      );
      outsideCloudflare = lib.filter (
        host: !lib.any (zone: lib.hasSuffix ".${zone}" ".${host}") (lib.attrNames data.zones)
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
          package = pkgs.caddy.withPlugins {
            plugins = [
              # for DNS-01 renewal of proxied vhosts
              "github.com/caddy-dns/cloudflare@v0.2.4"
              # for caddy-sso keycloak logins
              "github.com/greenpau/caddy-security@v1.1.62"
            ];
            hash = "sha256-J8DyAZdIEM1aQcdGVYnjYeaTrAdH1WjsU+OXeec1DJI=";
          };
          globalConfig = lib.mkMerge [
            ''
              metrics
            ''
            # Certificates for domains outside Cloudflare use the default HTTP-01 and TLS-ALPN challenges
            (lib.mkIf config.scottylabs.caddy.dnsChallenge ''
              acme_dns cloudflare {env.CF_DNS_API_TOKEN}
            '')
            # Real client IP for requests tunneled through Cloudflare
            (lib.mkIf (config.scottylabs.cloudflared.tunnelId != null) ''
              servers {
                trusted_proxies static 127.0.0.1/32 ::1/128
                client_ip_headers Cf-Connecting-Ip
              }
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

        services.anubis.instances = lib.mapAttrs' (
          site:
          { anubis, ... }:
          lib.nameValuePair (anubisInstance site) { settings.TARGET = anubis.upstream; }
        ) anubisSites;

        # Caddy proxies to Anubis's Unix sockets
        users.users = lib.mkIf (anubisSites != { }) {
          caddy.extraGroups = [ config.users.groups.anubis.name ];
        };
      };
    };

  scottylabs.observability.dashboards = [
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
            title = "Request rate by server";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (server) (rate(caddy_http_requests_total[5m]))";
                legend = "{{server}}";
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
            title = "5xx by server";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 16;
            };
            targets = [
              (grafana.target {
                expr = "sum by (server) (rate(caddy_http_requests_total{code=~\"5..\"}[5m]))";
                legend = "{{server}}";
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
                expr = "sum by (server) (caddy_http_requests_in_flight)";
                legend = "{{server}}";
              })
            ];
            defaults.unit = "short";
          })
        ];
      };
    }
  ];
}
