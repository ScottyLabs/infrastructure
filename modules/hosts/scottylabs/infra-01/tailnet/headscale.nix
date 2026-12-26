{
  config,
  grafana,
  keycloak,
  tailnet,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) headscale;
  spectrumPort = headscale.SPECTRUM.target;
  metricsPort = 9091;
in
{
  flake.dns.org.scottylabs.headscale = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 8085;
      extraConfig = "flush_interval -1";
    };
    # Headscale's HTTP upgrade needs Cloudflare Spectrum instead of Cloudflare Tunnel
    SPECTRUM = {
      worker = "headscale";
      port = 443;
      target = 8444;
    };
    STATE = "headscale";
    OIDC = {
      name = "Headscale";
      redirects = [ "/oidc/callback" ];
    };
    PROBE.path = "/health";
    METRICS.headscale.port = metricsPort;
  };

  flake.modules.nixos.scottylabs-infra-01 =
    { config, ... }:

    let
      aclPolicy = builtins.toJSON {
        groups = {
          "group:servers" = [ "servers@" ];
        };

        tagOwners = {
          "tag:server" = [ "group:servers" ];
        };

        acls = [
          {
            action = "accept";
            src = [ "*" ];
            dst = [ "*:*" ];
          }
        ];
      };
    in
    {
      scottylabs.backup.paths.headscale.paths = [
        config.services.headscale.settings.noise.private_key_path
      ];

      environment.etc."headscale/acl.json" = {
        text = aclPolicy;
        user = "headscale";
        group = "headscale";
        mode = "0400";
      };

      services.headscale = {
        enable = true;
        address = "127.0.0.1";
        inherit (headscale.PROXY) port;

        settings = {
          server_url = "https://${headscale.FQDN}";

          prefixes = {
            v4 = "100.64.0.0/10";
            v6 = "fd7a:115c:a1e0::/48";
          };

          derp = {
            urls = [ "https://controlplane.tailscale.com/derpmap/default" ];
            auto_update_enabled = true;
            update_frequency = "24h";
          };

          dns = {
            magic_dns = true;
            base_domain = tailnet.domain;
            nameservers.global = [
              "1.1.1.1"
              "8.8.8.8"
            ];
          };

          oidc = {
            inherit (keycloak) issuer;
            client_id = "headscale";
            client_secret_path = "/run/credentials/headscale.service/CLIENT_SECRET";
            scope = [
              "openid"
              "profile"
              "email"
            ];
            allowed_groups = [ "/projects/devops" ];
          };

          log.level = "info";

          metrics_listen_addr = "127.0.0.1:${toString metricsPort}";

          database = {
            type = "postgres";
            postgres = {
              host = "/run/postgresql";
              inherit (config.services.postgresql.settings) port;
              name = "headscale";
              user = "headscale";
            };
          };

          policy = {
            mode = "file";
            path = "/etc/headscale/acl.json";
          };

          trusted_proxies = [ "127.0.0.1/32" ];
        };
      };

      systemd.services.headscale = {
        vault.infraSecrets.CLIENT_SECRET = {
          path = "headscale-oidc";
          key = "CLIENT_SECRET";
        };
        restartTriggers = [ aclPolicy ];
        after = [
          "postgresql.target"
          "keycloak.service"
          "caddy.service"
        ];
        wants = [
          "postgresql.target"
          "keycloak.service"
          "caddy.service"
        ];
      };

      services.caddy = {
        virtualHosts."${headscale.FQDN}:${toString spectrumPort}".extraConfig = ''
          bind 127.0.0.1
          reverse_proxy ${headscale.PROXY.address} {
            ${headscale.PROXY.extraConfig}
          }
        '';

        # The spectrum-proxy Worker sends the client address in a PROXY protocol header
        globalConfig = ''
          servers 127.0.0.1:${toString spectrumPort} {
            listener_wrappers {
              proxy_protocol {
                allow 127.0.0.1/32
              }
              tls
            }
          }
        '';
      };

      # Let Headplane and tailscaled on this host skip Cloudflare Spectrum
      networking.hosts."127.0.0.1" = [ headscale.FQDN ];

      scottylabs.postgresql.databases = [ "headscale" ];
    };

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "headscale";
      source = grafana.dashboard {
        title = "Headscale";
        uid = "infra-headscale";
        from = "now-6h";
        panels = [
          (grafana.stat {
            title = "Nodes in store";
            pos = {
              h = 6;
              w = 6;
              x = 0;
              y = 0;
            };
            targets = [ (grafana.target { expr = "headscale_nodestore_nodes_total"; }) ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "MapResponses sent/sec";
            pos = {
              h = 8;
              w = 9;
              x = 6;
              y = 0;
            };
            targets = [
              (grafana.target {
                expr = "sum by (type) (rate(headscale_mapresponse_sent_total[5m]))";
                legend = "{{type}}";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "Endpoint updates from clients/sec";
            pos = {
              h = 8;
              w = 9;
              x = 15;
              y = 0;
            };
            targets = [
              (grafana.target {
                expr = "rate(headscale_mapresponse_endpoint_updates_total[5m])";
                legend = "updates";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "HTTP latency (p95)";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "histogram_quantile(0.95, sum by (le, path) (rate(headscale_http_duration_seconds_bucket[5m])))";
                legend = "{{path}}";
              })
            ];
            defaults.unit = "s";
          })
          (grafana.timeseries {
            title = "NodeStore operation duration (p95)";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "histogram_quantile(0.95, sum by (le, operation) (rate(headscale_nodestore_operation_duration_seconds_bucket[5m])))";
                legend = "{{operation}}";
              })
            ];
            defaults.unit = "s";
          })
        ];
      };
    }
  ];

  tofu.headscale = {
    imports = [ config.flake.modules.terranix.random ];

    cloudflare.token = "terranix-headscale";

    resource.random_password.headplane_cookie.length = 32;

    resource.vault_kv_secret_v2 = {
      headplane_cookie = {
        mount = "secret";
        name = "infra/headplane-cookie";
        data_json = "\${jsonencode({ SECRET = random_password.headplane_cookie.result })}";
      };
    };

    output = {
      headscale_client_secret = {
        value = "\${keycloak_openid_client.headscale.client_secret}";
        sensitive = true;
      };
      headplane_client_secret = {
        value = "\${keycloak_openid_client.headplane.client_secret}";
        sensitive = true;
      };
    };
  };
}
