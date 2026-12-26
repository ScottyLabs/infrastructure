{
  config,
  grafana,
  inputs,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) idp;
  managementPort = 9092;
in
{
  _module.args.keycloak.issuer = "https://${idp.FQDN}/realms/scottylabs";

  flake.dns.org.scottylabs.idp = {
    HOST = "scottylabs-infra-01";
    PROXY = {
      port = 8080;
      extraConfig = "header_up X-Forwarded-For {client_ip}";
    };
    STATE = "keycloak";
    COMMENT = "Keycloak";
    PROBE.path = "/realms/scottylabs/.well-known/openid-configuration";
    SECRETS.keycloak.restartUnits = [ "keycloak.service" ];
    METRICS.keycloak.port = managementPort;
  };

  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      pkgs,
      ...
    }:

    let
      keycloak-minecraft-idp = pkgs.fetchurl {
        url = "https://github.com/groundsgg/keycloak-minecraft-idp/releases/download/v1.1.3/keycloak-minecraft-idp-1.1.3.jar";
        hash = "sha256-tL+snexMXmrNTv6uFvZZbpfDQ+MQsOICAVkvDGHiR7U=";
      };

      keycloakFixSrc = pkgs.applyPatches {
        src = pkgs.fetchFromGitHub {
          owner = "keycloak";
          repo = "keycloak";
          tag = pkgs.keycloak.version;
          sparseCheckout = [
            "services/src/main/java/org/keycloak/broker/oidc"
            "services/src/main/java/org/keycloak/services/resources"
            "services/src/main/java/org/keycloak/social/gitlab"
            "server-spi-private/src/main/java/org/keycloak/authorization/fgap/evaluation"
          ];
          hash = "sha256-BnuC96ZARXBg/2KbraAGdL3MHwjVM4Cih2EdsCXf7Ms=";
        };
        patches = [
          # TODO: https://github.com/keycloak/keycloak/pull/53256
          (pkgs.fetchpatch {
            url = "https://github.com/keycloak/keycloak/commit/57e34463eea22148cd92285ecb5de31e3f22e9f9.patch";
            includes = [ "services/src/main/*" ];
            hash = "sha256-CS9viYzTYcRmt7je4QFOtZTeLnPJKzaClmdeGIF0AV0=";
          })
          # TODO: https://github.com/keycloak/keycloak/issues/50740
          (pkgs.fetchpatch {
            url = "https://github.com/keycloak/keycloak/commit/eb3ac9a4ba.patch";
            includes = [ "server-spi-private/src/main/*" ];
            hash = "sha256-cl/MRCyYNqRJwS0gSovsfQwlqifVK+AFrrEL9GcU7bA=";
          })
        ];
      };
      keycloak = pkgs.keycloak.overrideAttrs (old: {
        nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.jdk_headless ];
        # recompile patched classes against the shipped jars, before kc.sh build indexes them
        preBuild = (old.preBuild or "") + ''
          java_src=${keycloakFixSrc}/services/src/main/java/org/keycloak
          javac --release 17 -proc:none -nowarn -encoding UTF-8 \
            -cp 'lib/lib/main/*:lib/lib/boot/*' -d patched-classes \
            $java_src/broker/oidc/AbstractOAuth2IdentityProvider.java \
            $java_src/broker/oidc/OIDCIdentityProvider.java \
            $java_src/services/resources/IdentityBrokerService.java \
            $java_src/social/gitlab/GitLabIdentityProvider.java
          jar uf lib/lib/main/org.keycloak.keycloak-services-${old.version}.jar -C patched-classes .
          rm -r patched-classes

          javac --release 17 -proc:none -nowarn -encoding UTF-8 \
            -cp 'lib/lib/main/*:lib/lib/boot/*' -d patched-classes \
            ${keycloakFixSrc}/server-spi-private/src/main/java/org/keycloak/authorization/fgap/evaluation/FGAPEvaluation.java
          jar uf lib/lib/main/org.keycloak.keycloak-server-spi-private-${old.version}.jar -C patched-classes .
          rm -r patched-classes
        '';
      });
    in
    {
      systemd.services.keycloak = {
        serviceConfig = {
          EnvironmentFile = config.sops.secrets.keycloak.path;
          Restart = "on-failure";
          RestartSec = 5;
        };

        environment = {
          # Issuer for keycloak-events webhook tokens
          KC_HOSTNAME = config.services.keycloak.settings.hostname;
          # keycloak-events catch-all webhook for discord-verify
          WEBHOOK_URI = "https://verify.scottylabs.org/api/keycloak-events";
          WEBHOOK_AUTH_TYPE = "bearer";
          WEBHOOK_AUDIENCE = "https://verify.scottylabs.org";
        };

        # Read by the file vault as ${vault.smtp} in each realm's SMTP password
        vault.infraSecrets = {
          scottylabs_smtp = {
            path = "cloudflare-smtp";
            key = "TOKEN";
          };
          terrier_smtp = {
            path = "cloudflare-smtp";
            key = "TOKEN";
          };
        };
      };

      services.keycloak = {
        enable = true;
        package = keycloak;
        database = {
          type = "postgresql";
          createLocally = false;
          host = "/run/postgresql";
          name = "keycloak";
          username = "keycloak";
          useSSL = false;
        };

        settings = {
          hostname = "https://${idp.FQDN}";
          hostname-strict = true;
          hostname-backchannel-dynamic = true;
          proxy-headers = "xforwarded";
          proxy-trusted-addresses = "127.0.0.1";
          http-enabled = true;
          http-host = "127.0.0.1";
          http-port = idp.PROXY.port;
          log-level = "org.keycloak.broker:debug,org.keycloak.events:debug,org.keycloak.saml:debug,org.keycloak.federation.ldap:debug";
          features = "scripts,identity-brokering-api:v2";
          metrics-enabled = true;
          health-enabled = true;
          http-management-port = managementPort;
          vault = "file";
          vault-dir = "/run/credentials/keycloak.service";
        };

        themes = {
          terrier = pkgs.runCommand "keycloak-terrier-theme" { } ''
            cp -r ${./theme} $out
          '';
          brokered = pkgs.runCommand "keycloak-brokered-theme" { } ''
            cp -r ${./brokered-theme} $out
          '';
        };

        plugins = with config.services.keycloak.package.plugins; [
          apple-identity-provider-keycloak
          keycloak-discord
          keycloak-remember-me-authenticator
          keycloak-minecraft-idp
          (import inputs.nixpkgs-keycloak-events {
            inherit (pkgs.stdenv.hostPlatform) system;
            config.allowUnfree = true;
          }).keycloak.plugins.keycloak-events
        ];
      };

      scottylabs.postgresql.databases = [ "keycloak" ];
    };

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "keycloak";
      source = grafana.dashboard {
        title = "Keycloak";
        uid = "infra-keycloak";
        from = "now-6h";
        panels = [
          (grafana.timeseries {
            title = "Login-action activity by status";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 0;
            };
            targets = [
              (grafana.target {
                expr = "sum by (status) (rate(http_server_requests_seconds_count{job=\"keycloak\",uri=~\".*login-actions.*\"}[5m]))";
                legend = "{{status}}";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "OIDC token-endpoint activity";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 0;
            };
            targets = [
              (grafana.target {
                expr = "sum by (status) (rate(http_server_requests_seconds_count{job=\"keycloak\",uri=\"/realms/{realm}/protocol/{protocol}/token\",method=\"POST\"}[5m]))";
                legend = "{{status}}";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "Total HTTP response rate by status";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (status) (rate(http_server_requests_seconds_count{job=\"keycloak\",uri!=\"/metrics\"}[5m]))";
                legend = "{{status}}";
              })
            ];
            defaults = {
              unit = "ops";
              custom = {
                stacking = {
                  mode = "normal";
                };
              };
            };
          })
          (grafana.timeseries {
            title = "Error responses (4xx + 5xx)";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 8;
            };
            targets = [
              (grafana.target {
                expr = "sum by (status, uri) (rate(http_server_requests_seconds_count{job=\"keycloak\",outcome=~\"CLIENT_ERROR|SERVER_ERROR\"}[5m]))";
                legend = "{{status}} {{uri}}";
              })
            ];
            defaults.unit = "ops";
          })
          (grafana.timeseries {
            title = "JVM heap used / committed / max";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 16;
            };
            targets = [
              (grafana.target {
                expr = "sum(jvm_memory_used_bytes{job=\"keycloak\",area=\"heap\"})";
                legend = "used";
              })
              (grafana.target {
                expr = "sum(jvm_memory_committed_bytes{job=\"keycloak\",area=\"heap\"})";
                legend = "committed";
              })
              (grafana.target {
                expr = "sum(jvm_memory_max_bytes{job=\"keycloak\",area=\"heap\"} > 0)";
                legend = "max";
              })
            ];
            defaults.unit = "bytes";
          })
          (grafana.timeseries {
            title = "DB connection pool";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 16;
            };
            targets = [
              (grafana.target {
                expr = "agroal_active_count";
                legend = "active";
              })
              (grafana.target {
                expr = "agroal_available_count";
                legend = "available";
              })
            ];
            defaults.unit = "short";
          })
          (grafana.timeseries {
            title = "GC time rate";
            pos = {
              h = 8;
              w = 12;
              x = 0;
              y = 24;
            };
            targets = [
              (grafana.target {
                expr = "sum by (gc) (rate(jvm_gc_pause_seconds_sum{job=\"keycloak\"}[5m]))";
                legend = "{{gc}}";
              })
            ];
            defaults.unit = "s";
          })
          (grafana.timeseries {
            title = "Cache size";
            pos = {
              h = 8;
              w = 12;
              x = 12;
              y = 24;
            };
            targets = [
              (grafana.target {
                expr = "cache_size";
                legend = "{{cache}}";
              })
            ];
            defaults.unit = "short";
          })
        ];
      };
    }
  ];

  tofu.keycloak = config.flake.modules.terranix.keycloak;

  scottylabs.observability.alerts.rules = [
    {
      name = "keycloak-down";
      source = grafana.upAlert {
        name = "keycloak";
        job = "keycloak";
        uid = "infra-keycloak-down";
        title = "Keycloak down";
        severity = "critical";
        summary = "Keycloak (SSO) is not responding to Prometheus scrapes";
        duration = "2m";
      };
    }
  ];
}
