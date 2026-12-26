{ config, grafana, ... }:
let
  inherit (config.flake.dns.org.scottylabs)
    cdn
    docs
    s3
    ;

  # Serves the bucket whose global alias is the Host header
  web = bucket: {
    port = 3902;
    extraConfig = "header_up Host ${bucket}";
  };
in
{
  flake.dns.org.scottylabs = {
    s3 = {
      HOST = "scottylabs-infra-01";
      PROXY.port = 3900;
      STATE = "garage";
      COMMENT = "Garage S3-compatible object storage";
      PROBE.status = 403;
      SECRETS.garage.restartUnits = [ "garage.service" ];
    };

    assets = {
      HOST = "scottylabs-infra-01";
      PROXY = web "scottylabs-assets";
      STATE = "garage";
      COMMENT = "Garage public-read website endpoint for the scottylabs-assets bucket";
      PROBE.status = 404;
    };

    # Per-project buckets, /<repo>/<key> serves <key> from cdn-<repo>
    cdn = {
      HOST = "scottylabs-infra-01";
      PROXY = web "cdn-{re.seg.1}";
      STATE = "garage";
      COMMENT = "Garage public-read CDN";
      PROBE.status = 400;
    };

    docs = {
      HOST = "scottylabs-infra-01";
      PROXY = web "scottylabs-docs";
      STATE = "garage";
      COMMENT = "ScottyLabs documentation hub (Garage scottylabs-docs bucket)";
      PROBE.status = 307;
    };

    garage = {
      HOST = "scottylabs-infra-01";
      PROXY.port = 3903;
      STATE = "garage-webadmin";
      COMMENT = "Garage web admin UI fronted by caddy with Keycloak OIDC";
      SSO.id = "garage-webadmin";
      OIDC.name = "Garage Web Admin";
      METRICS.garage = { };
    };
  };

  flake.modules.nixos.scottylabs-infra-01 = {
    scottylabs.garage.domain = s3.FQDN;

    scottylabs.backup.garage = {
      scottylabs-docs.enable = false;
      sccache.enable = false;
    };

    services.caddy.virtualHosts.${cdn.FQDN}.extraConfig = ''
      @cdn path_regexp seg ^/([^/]+)/(.*)$
      rewrite @cdn /{re.seg.2}
    '';

    # Documentation hub static site served from Garage
    # Accept text/markdown negotiation serves pre-built .md files
    services.caddy.virtualHosts.${docs.FQDN}.extraConfig = ''
      # Accept Markdown: https://acceptmarkdown.com/recipes/caddy
      @markdown header Accept *text/markdown*

      @markdownHtml {
        header Accept *text/markdown*
        path_regexp html ^(?P<stem>.+)\.html$
      }
      rewrite @markdownHtml /{re.html.stem}.md

      @markdownIndex {
        header Accept *text/markdown*
        path_regexp /$
        not path_regexp \.md$
      }
      rewrite @markdownIndex {path}index.md

      @markdownNoSlash {
        header Accept *text/markdown*
        not path_regexp \.md$
        not path_regexp \.html$
        not path_regexp /$
      }
      rewrite @markdownNoSlash {path}/index.md

      header @markdown >Content-Type "text/markdown; charset=utf-8"
      header Vary "Accept"
    '';
  };

  scottylabs.observability.alerts.rules = [
    {
      name = "garage-unhealthy";
      source = grafana.promAlert {
        name = "garage";
        uid = "infra-garage-unhealthy";
        title = "Garage unhealthy";
        expr = "garage_cluster_healthy == bool 0";
        severity = "critical";
        summary = "Garage on {{ $labels.instance }} reports its cluster as unhealthy";
        duration = "5m";
      };
    }
  ];

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "garage";
      source = grafana.dashboard {
        title = "Garage / S3";
        uid = "infra-garage";
        panels = grafana.grid [
          (grafana.stat {
            title = "Cluster healthy";
            pos = {
              h = 6;
              w = 6;
            };
            targets = [
              (grafana.target {
                expr = "garage_cluster_healthy";
                legend = "{{instance}}";
              })
            ];
            defaults.mappings = [
              {
                type = "value";
                options = {
                  "0" = {
                    text = "DEGRADED";
                    color = "red";
                  };
                  "1" = {
                    text = "healthy";
                    color = "green";
                  };
                };
              }
            ];
          })
          (grafana.stat {
            title = "Connected nodes";
            pos = {
              h = 6;
              w = 6;
            };
            targets = [
              (grafana.target {
                expr = "garage_cluster_connected_nodes";
                legend = "{{instance}}";
              })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "API request rate by operation";
            pos = {
              h = 8;
              w = 12;
            };
            targets = [
              (grafana.target {
                expr = "sum by (instance, api_endpoint) (rate(garage_api_s3_requests_total[5m]))";
                legend = "{{api_endpoint}} on {{instance}}";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "API error rate";
            pos = {
              h = 8;
              w = 12;
            };
            targets = [
              (grafana.target {
                expr = "sum by (instance, api_endpoint) (rate(garage_api_s3_errors_total[5m]))";
                legend = "{{api_endpoint}} on {{instance}}";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "API latency (p95)";
            pos = {
              h = 8;
              w = 12;
            };
            targets = [
              (grafana.target {
                expr = "histogram_quantile(0.95, sum by (le, instance, api_endpoint) (rate(garage_api_s3_request_duration_bucket[5m])))";
                legend = "{{api_endpoint}} on {{instance}}";
              })
            ];
            defaults.unit = "s";
          })
          (grafana.timeseries {
            title = "Local disk used vs available";
            pos = {
              h = 8;
              w = 12;
            };
            targets = [
              (grafana.target {
                expr = "garage_local_disk_total - garage_local_disk_avail";
                legend = "used on {{instance}}";
              })
              (grafana.target {
                expr = "garage_local_disk_avail";
                legend = "available on {{instance}}";
              })
            ];
            defaults.unit = "bytes";
          })
          (grafana.timeseries {
            title = "Block I/O bytes/sec";
            pos = {
              h = 8;
              w = 12;
            };
            targets = [
              (grafana.target {
                expr = "rate(garage_block_bytes_read_total[5m])";
                legend = "read on {{instance}}";
              })
              (grafana.target {
                expr = "rate(garage_block_bytes_written_total[5m])";
                legend = "write on {{instance}}";
              })
            ];
            defaults.unit = "Bps";
          })
          (grafana.timeseries {
            title = "Block resync queue length";
            pos = {
              h = 8;
              w = 24;
            };
            targets = [
              (grafana.target {
                expr = "garage_block_resync_queue_length";
                legend = "{{instance}}";
              })
            ];
            defaults.unit = "short";
          })
        ];
      };
    }
  ];

  tofu.garage = {
    imports = [ config.flake.modules.terranix.garage ];

    resource.garage_bucket = {
      tofu_state.global_alias = "tofu-state";
      # Org-wide static assets that outlive any single kennel deployment
      scottylabs_assets = {
        global_alias = "scottylabs-assets";
        website_enabled = true;
        website_index_document = "index.html";
      };
      # Documentation hub, uploaded by documentation CI
      scottylabs_docs = {
        global_alias = "scottylabs-docs";
        website_enabled = true;
        website_index_document = "index.html";
      };
      # Shared sccache compilation cache for Rust builds
      sccache.global_alias = "sccache";
    };

    resource.garage_key = {
      governance.name = "governance-tofu";
      infra_tofu_state.name = "infra-tofu-state";
      scottylabs_assets_writer.name = "scottylabs-assets-writer";
      scottylabs_docs_writer.name = "scottylabs-docs-writer";
      sccache.name = "sccache";
      sccache_reader.name = "sccache-reader";
    };

    resource.garage_bucket_permission = {
      governance_tofu_state = {
        access_key_id = "\${garage_key.governance.id}";
        bucket_id = "\${garage_bucket.tofu_state.id}";
        read = true;
        write = true;
        owner = true;
      };
      infra_tofu_state = {
        access_key_id = "\${garage_key.infra_tofu_state.id}";
        bucket_id = "\${garage_bucket.tofu_state.id}";
        read = true;
        write = true;
        owner = true;
      };
      scottylabs_assets_writer = {
        access_key_id = "\${garage_key.scottylabs_assets_writer.id}";
        bucket_id = "\${garage_bucket.scottylabs_assets.id}";
        read = true;
        write = true;
        owner = true;
      };
      scottylabs_docs_writer = {
        access_key_id = "\${garage_key.scottylabs_docs_writer.id}";
        bucket_id = "\${garage_bucket.scottylabs_docs.id}";
        read = true;
        write = true;
        owner = true;
      };
      sccache = {
        access_key_id = "\${garage_key.sccache.id}";
        bucket_id = "\${garage_bucket.sccache.id}";
        read = true;
        write = true;
        owner = false;
      };
      sccache_reader = {
        access_key_id = "\${garage_key.sccache_reader.id}";
        bucket_id = "\${garage_bucket.sccache.id}";
        read = true;
        write = false;
        owner = false;
      };
    };

    resource.vault_kv_secret_v2.sccache_s3 = {
      mount = "secret";
      name = "shared/sccache";
      data_json = "\${jsonencode({ AWS_ACCESS_KEY_ID = garage_key.sccache.id, AWS_SECRET_ACCESS_KEY = garage_key.sccache.secret_access_key })}";
    };

    output = {
      governance_access_key_id = {
        value = "\${garage_key.governance.id}";
        sensitive = true;
      };
      governance_secret_access_key = {
        value = "\${garage_key.governance.secret_access_key}";
        sensitive = true;
      };
      infra_tofu_state_access_key_id = {
        value = "\${garage_key.infra_tofu_state.id}";
        sensitive = true;
      };
      infra_tofu_state_secret_access_key = {
        value = "\${garage_key.infra_tofu_state.secret_access_key}";
        sensitive = true;
      };
      scottylabs_assets_writer_access_key_id = {
        value = "\${garage_key.scottylabs_assets_writer.id}";
        sensitive = true;
      };
      scottylabs_assets_writer_secret_access_key = {
        value = "\${garage_key.scottylabs_assets_writer.secret_access_key}";
        sensitive = true;
      };
      scottylabs_docs_writer_access_key_id = {
        value = "\${garage_key.scottylabs_docs_writer.id}";
        sensitive = true;
      };
      scottylabs_docs_writer_secret_access_key = {
        value = "\${garage_key.scottylabs_docs_writer.secret_access_key}";
        sensitive = true;
      };
      sccache_reader_access_key_id = {
        value = "\${garage_key.sccache_reader.id}";
        sensitive = true;
      };
      sccache_reader_secret_access_key = {
        value = "\${garage_key.sccache_reader.secret_access_key}";
        sensitive = true;
      };
    };
  };

  tofu.garage-webadmin.output.garage_webadmin_client_secret = {
    value = "\${keycloak_openid_client.garage_webadmin.client_secret}";
    sensitive = true;
  };
}
