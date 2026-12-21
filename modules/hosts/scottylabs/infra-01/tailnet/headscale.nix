{ config, grafana, ... }:
let
  spectrumPort = 8444;
in
{
  flake.modules.nixos.scottylabs-infra-01-headscale =
    {
      config,
      lib,
      ...
    }:

    let
      cfg = config.scottylabs.tailnet.headscale;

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
      options.scottylabs.tailnet.headscale = {
        enable = lib.mkEnableOption "Headscale coordination server";

        domain = lib.mkOption {
          type = lib.types.str;
          default = "headscale.scottylabs.org";
          description = "Public hostname for the headscale API.";
        };

        address = lib.mkOption {
          type = lib.types.str;
          default = "127.0.0.1";
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 8085;
        };

        metricsPort = lib.mkOption {
          type = lib.types.port;
          default = 9091;
        };

        baseDomain = lib.mkOption {
          type = lib.types.str;
          default = "tail.scottylabs.org";
          description = "MagicDNS base domain.";
        };

        oidcIssuer = lib.mkOption {
          type = lib.types.str;
          default = "https://idp.scottylabs.org/realms/scottylabs";
        };

        oidcClientSecretFile = lib.mkOption {
          type = lib.types.path;
          description = "Path to Keycloak OIDC client_secret for headscale.";
        };

        allowedGroups = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ "/projects/devops" ];
          description = "Keycloak groups that may register nodes via OIDC.";
        };
      };

      config = lib.mkIf cfg.enable {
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
          inherit (cfg) address;
          inherit (cfg) port;

          settings = {
            server_url = "https://${cfg.domain}";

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
              base_domain = cfg.baseDomain;
              nameservers.global = [
                "1.1.1.1"
                "8.8.8.8"
              ];
            };

            oidc = {
              issuer = cfg.oidcIssuer;
              client_id = "headscale";
              client_secret_path = cfg.oidcClientSecretFile;
              scope = [
                "openid"
                "profile"
                "email"
              ];
              allowed_groups = cfg.allowedGroups;
            };

            log.level = "info";

            metrics_listen_addr = "${cfg.address}:${toString cfg.metricsPort}";

            database = {
              type = "postgres";
              postgres = {
                host = "/run/postgresql";
                port = 5432;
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

        services.caddy =
          let
            site = ''
              reverse_proxy ${cfg.address}:${toString cfg.port} {
                flush_interval -1
              }
            '';
          in
          {
            virtualHosts = {
              ${cfg.domain}.extraConfig = site;
              "${cfg.domain}:${toString spectrumPort}".extraConfig = ''
                bind 127.0.0.1
                ${site}
              '';
            };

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
        networking.hosts."127.0.0.1" = [ cfg.domain ];

        scottylabs.postgresql.databases = [ "headscale" ];
      };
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

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.headscale = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.keycloak
          config.flake.modules.terranix.random
          config.flake.modules.terranix.spectrum-proxy
          {
            terraform.backend.s3.key = "services/headscale.tfstate";
            cloudflare.token = "terranix-headscale";

            dns.headplane = {
              name = "headplane";
              tunnel = "scottylabs-infra-01";
              comment = "Headplane web UI for Headscale";
            };

            # Headscale's HTTP upgrade needs Cloudflare Spectrum instead of Cloudflare Tunnel
            spectrumProxy.apps.headscale = {
              zone = "scottylabs.org";
              hostname = "headscale.scottylabs.org";
              port = 443;
              target = "127.0.0.1:${toString spectrumPort}";
            };

            resource.keycloak_openid_client = {
              headscale = {
                realm_id = "\${data.keycloak_realm.scottylabs.id}";
                client_id = "headscale";
                name = "Headscale";
                enabled = true;
                access_type = "CONFIDENTIAL";
                standard_flow_enabled = true;
                direct_access_grants_enabled = false;
                valid_redirect_uris = [ "https://headscale.scottylabs.org/oidc/callback" ];
              };
              headplane = {
                realm_id = "\${data.keycloak_realm.scottylabs.id}";
                client_id = "headplane";
                name = "Headplane";
                enabled = true;
                access_type = "CONFIDENTIAL";
                standard_flow_enabled = true;
                direct_access_grants_enabled = false;
                valid_redirect_uris = [ "https://headplane.scottylabs.org/admin/oidc/callback" ];
              };
            };

            resource.keycloak_openid_group_membership_protocol_mapper = {
              headscale_groups = {
                realm_id = "\${data.keycloak_realm.scottylabs.id}";
                client_id = "\${keycloak_openid_client.headscale.id}";
                name = "groups";
                claim_name = "groups";
                full_path = true;
              };
              headplane_groups = {
                realm_id = "\${data.keycloak_realm.scottylabs.id}";
                client_id = "\${keycloak_openid_client.headplane.id}";
                name = "groups";
                claim_name = "groups";
                full_path = true;
              };
            };

            resource.random_password.headplane_cookie.length = 32;

            resource.vault_kv_secret_v2 = {
              headscale_oidc = {
                mount = "secret";
                name = "infra/headscale-oidc";
                data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.headscale.client_secret })}";
              };
              headplane_oidc = {
                mount = "secret";
                name = "infra/headplane-oidc";
                data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.headplane.client_secret })}";
              };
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
          }
        ];
      };
    };
}
