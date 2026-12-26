{
  config,
  data,
  grafana,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) s3;
  # Restic snapshots and pgBackRest full backups
  retentionDays = 90;

  jobs = "(restic-backups|pgbackrest|forgejo-dump)";
in
{
  flake.modules.nixos.global =
    {
      config,
      host,
      lib,
      pkgs,
      ...
    }:

    let
      cfg = config.scottylabs.backup;

      endpoint = "${data.cloudflareAccount}.r2.cloudflarestorage.com";
      # Provisioned by the cloudflare-tokens terranix configuration
      credentials = "secret/data/infra/cloudflare-backups-${host.SYSTEM.id}";
      credentialsFile = "/run/backup/r2.env";

      postgres = config.services.postgresql.enable;
      garage = config.services.garage.enable;

      garageMirror = "/var/lib/backup-garage";

      daily = {
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "1h";
      };

      resticJob =
        repository: job:
        {
          repository = "s3:https://${endpoint}/${cfg.bucket}/restic/${repository}";
          passwordFile = config.sops.secrets.restic.path;
          environmentFile = credentialsFile;
          extraOptions = [ "s3.region=auto" ];
          initialize = true;
          timerConfig = daily;
          pruneOpts = [ "--keep-within ${toString retentionDays}d" ];
        }
        // job;

      valkeyJobs = lib.concatMapAttrs (name: dir: {
        "valkey-${name}" = resticJob "valkey-${name}" {
          paths = [ dir ];
          # Only the complete dump.rdb files
          exclude = [
            "temp-*"
            "appendonlydir"
          ];
          extraBackupArgs = [ "--retry-lock 5m" ];
          timerConfig.OnCalendar = "*:0/5";
          pruneOpts = [ ];
        };

        # Prune daily since backups happen every 5 minutes
        "valkey-${name}-prune" = resticJob "valkey-${name}" {
          initialize = false;
          pruneOpts = [
            "--retry-lock 5m"
            "--keep-within 2d"
            "--keep-daily ${toString retentionDays}"
          ];
        };
      }) cfg.valkey;

      sqliteJobs = lib.mapAttrs' (
        name: path:
        lib.nameValuePair "sqlite-${name}" (
          resticJob "sqlite-${name}" {
            command = [
              (lib.getExe pkgs.sqlite)
              path
              ".dump"
            ];
            extraBackupArgs = [ "--stdin-filename ${name}.sql" ];
          }
        )
      ) cfg.sqlite;

      pathJobs = lib.mapAttrs (
        name: source:
        resticJob name {
          inherit (source) paths exclude timerConfig;
        }
      ) cfg.paths;

      garageFilters = pkgs.writeText "garage-backup-filters" (
        lib.concatLines (
          lib.concatLists (
            lib.mapAttrsToList (
              bucket: settings:
              if settings.enable then
                map (pattern: "- ${bucket}/${pattern}") settings.exclude
              else
                [ "- ${bucket}/**" ]
            ) cfg.garage
          )
        )
      );

      garageJobs = lib.optionalAttrs garage {
        garage = resticJob "garage" {
          paths = [ garageMirror ];
          # Grant on every run to cover buckets that governance and kennel create
          backupPrepareCommand = ''
            #!${pkgs.runtimeShell}
            set -eu
            for bucket in $(${lib.getExe config.services.garage.package} json-api ListBuckets | ${lib.getExe pkgs.jq} -r '.[].id'); do
              ${lib.getExe config.services.garage.package} json-api AllowBucketKey "{\"bucketId\": \"$bucket\", \"accessKeyId\": \"$RCLONE_CONFIG_GARAGE_ACCESS_KEY_ID\", \"permissions\": {\"read\": true, \"write\": false, \"owner\": false}}" >/dev/null
            done
            ${lib.getExe pkgs.rclone} sync --fast-list --delete-excluded --filter-from ${garageFilters} garage: ${garageMirror}
          '';
        };
      };

      resticJobs = valkeyJobs // sqliteJobs // pathJobs // garageJobs;
    in
    {
      options.scottylabs.backup = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = postgres || resticJobs != { };
          defaultText = lib.literalMD "whether the host runs PostgreSQL or Garage, or registers a SQLite database, Valkey directory, or paths";
          description = "Offsite backups to Cloudflare R2";
        };

        bucket = lib.mkOption {
          type = lib.types.str;
          default = "${host.SYSTEM.id}-backups";
          readOnly = true;
          description = "R2 bucket created by the backups terranix configuration";
        };

        sqlite = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = "SQLite databases dumped daily (name -> database file)";
        };

        valkey = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = "Directories of Valkey RDB files backed up every 5 minutes (name -> directory)";
        };

        paths = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                paths = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  description = "Files and directories to back up";
                };
                exclude = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "restic exclude patterns";
                };
                timerConfig = lib.mkOption {
                  type = lib.types.nullOr (lib.types.attrsOf lib.types.unspecified);
                  default = daily;
                  description = "When to back up, or null when another unit starts restic-backups-<name>";
                };
              };
            }
          );
          default = { };
          description = "Files backed up as is, each to its own restic repository";
        };

        garage = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                enable = lib.mkOption {
                  type = lib.types.bool;
                  default = true;
                  description = "Whether to back up the bucket";
                };
                exclude = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "rclone exclude patterns";
                };
              };
            }
          );
          default = { };
          description = "Overrides for Garage buckets, all of which are backed up by default (global alias -> settings)";
        };
      };

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          {
            systemd.tmpfiles.rules = [ "d /run/backup 0700 root root -" ];

            services.vault.agents.default.settings.template = [
              {
                destination = credentialsFile;
                perms = "0400";
                contents = ''
                  {{ with secret "${credentials}" }}AWS_ACCESS_KEY_ID={{ .Data.data.ACCESS_KEY_ID }}
                  AWS_SECRET_ACCESS_KEY={{ .Data.data.SECRET_ACCESS_KEY }}{{ end }}
                '';
              }
            ];
          }

          (lib.mkIf (resticJobs != { }) {
            services.restic.backups = resticJobs;
          })

          (lib.mkIf garage {
            # Keep out of btrbk snapshots
            systemd.tmpfiles.rules = [ "v ${garageMirror} 0700 root root -" ];

            systemd.services.restic-backups-garage = {
              after = [ "garage.service" ];
              environment = {
                RCLONE_CONFIG_GARAGE_TYPE = "s3";
                RCLONE_CONFIG_GARAGE_PROVIDER = "Other";
                RCLONE_CONFIG_GARAGE_ENDPOINT = "http://${s3.PROXY.address}";
                RCLONE_CONFIG_GARAGE_REGION = config.services.garage.settings.s3_api.s3_region;
                RCLONE_CONFIG_GARAGE_FORCE_PATH_STYLE = "true";
              };
              serviceConfig.EnvironmentFile = lib.mkForce [
                credentialsFile
                config.services.garage.environmentFile
                config.sops.secrets.garage-backup.path
              ];
            };
          })

          (lib.mkIf postgres {
            # TODO: https://github.com/pgbackrest/pgbackrest/commit/228203e595484966c8c042ceb8e52346fb634e88
            nixpkgs.overlays = [
              (_: prev: {
                pgbackrest = prev.pgbackrest.overrideAttrs (old: {
                  version = "2.61.0dev-unstable-2026-11-20";
                  src = prev.fetchFromGitHub {
                    owner = "pgbackrest";
                    repo = "pgbackrest";
                    rev = "228203e595484966c8c042ceb8e52346fb634e88";
                    hash = "sha256-7/NH3DNAchBLeqk7NDF48nNzOPqc3uWiqnBXSxMBOYE=";
                  };
                  nativeBuildInputs = prev.lib.remove prev.python3 old.nativeBuildInputs ++ [
                    (prev.python3.withPackages (ps: [ ps.pyyaml ]))
                  ];
                  # The source tree now has its own build/ directory
                  mesonBuildDir = "_build";
                  mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Dlibsystemd=disabled" ];
                  postPatch = "patchShebangs build";
                });
              })
            ];

            services.pgbackrest = {
              enable = true;
              settings = {
                # Return from archive_command before the upload finishes, queueing WAL in the spool
                archive-async = true;
                spool-path = "/var/lib/postgresql/pgbackrest-spool";
                compress-type = "zst";
                process-max = 2;
                # Checkpoint as soon as a backup starts instead of waiting for the next scheduled one
                start-fast = true;
              };

              repos.r2 = {
                type = "s3";
                path = "/pgbackrest";
                s3-bucket = cfg.bucket;
                s3-endpoint = endpoint;
                s3-region = "auto";
                # Encrypt before upload with the passphrase from sops
                cipher-type = "aes-256-cbc";
                # Expire full backups by age, along with the WAL that only they need
                retention-full-type = "time";
                retention-full = retentionDays;
                # Pack small files into larger objects to cut R2 requests
                bundle = true;
                # Store only the changed blocks of changed files
                block = true;
              };

              stanzas.default = {
                instances.localhost.socket-path = "/run/postgresql";
                jobs = {
                  full = {
                    schedule = "Sun 04:00";
                    type = "full";
                  };
                  diff = {
                    schedule = "Mon..Sat 04:00";
                    type = "diff";
                  };
                };
              };
            };

            # Switch WAL segments every minute so at most a minute of writes is missing from R2
            services.postgresql.settings.archive_timeout = 60;

            environment.etc = {
              "pgbackrest/conf.d/cipher.conf".source = config.sops.secrets.pgbackrest.path;
              "pgbackrest/conf.d/r2.conf".source = "/run/pgbackrest/r2.conf";
            };

            # Avoid vault credentials on postgresql.service, since OpenBao depends on it
            services.vault.agents.default.settings.template = [
              {
                destination = "/run/pgbackrest/r2.conf";
                perms = "0444";
                contents = ''
                  [global]
                  {{ with secret "${credentials}" }}repo1-s3-key={{ .Data.data.ACCESS_KEY_ID }}
                  repo1-s3-key-secret={{ .Data.data.SECRET_ACCESS_KEY }}{{ end }}
                '';
              }
            ];

            systemd.tmpfiles.rules = [
              "d /var/lib/postgresql/pgbackrest-spool 0750 postgres postgres -"
            ];
          })
        ]
      );
    };

  scottylabs.observability.dashboards = [
    {
      folder = "infra";
      name = "backups";
      source = grafana.dashboard {
        title = "Backups";
        uid = "infra-backups";
        panels = grafana.grid [
          (grafana.table {
            title = "Last run";
            pos = {
              w = 12;
              h = 16;
            };
            targets = [
              (grafana.target {
                expr = "sort(max by (instance, name) (node_systemd_timer_last_trigger_seconds{name=~\"${jobs}.*\"})) * 1000";
                format = "table";
                instant = true;
              })
            ];
            defaults.unit = "dateTimeFromNow";
            transformations = [
              {
                id = "organize";
                options.excludeByName.Time = true;
              }
            ];
          })
          (grafana.table {
            title = "Failing";
            pos = {
              w = 12;
              h = 16;
            };
            targets = [
              (grafana.target {
                expr = "node_systemd_unit_state{name=~\"${jobs}.*[.]service\",state=\"failed\"} == 1";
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
                  job = true;
                  state = true;
                  type = true;
                };
              }
            ];
          })
        ];
      };
    }
  ];

  scottylabs.observability.alerts.rules = [
    {
      name = "backup-late";
      source = grafana.thresholdAlert {
        name = "backups";
        uid = "infra-backup-late";
        title = "Backup hasn't run";
        expr = "time() - node_systemd_timer_last_trigger_seconds{name=~\"(restic-backups|forgejo-dump).*\"}";
        threshold = 36 * 60 * 60;
        severity = "critical";
        summary = "{{ $labels.name }} on {{ $labels.instance }} last ran {{ $values.A.Value | humanizeDuration }} ago";
        duration = "1h";
      };
    }
    {
      name = "postgres-backup-late";
      source = grafana.thresholdAlert {
        name = "backups";
        uid = "infra-postgres-backup-late";
        title = "PostgreSQL backup hasn't run";
        expr = "time() - max by (instance) (node_systemd_timer_last_trigger_seconds{name=~\"pgbackrest.*\"})";
        threshold = 36 * 60 * 60;
        severity = "critical";
        summary = "PostgreSQL on {{ $labels.instance }} was last backed up {{ $values.A.Value | humanizeDuration }} ago";
        duration = "1h";
      };
    }
    {
      name = "backup-failing";
      source = grafana.promAlert {
        name = "backups";
        uid = "infra-backup-failing";
        title = "Backup failing";
        # About four failed runs in a row for the 5-minute jobs
        expr = "avg_over_time(node_systemd_unit_state{name=~\"${jobs}.*[.]service\",state=\"failed\"}[30m]) > bool 0.5";
        severity = "critical";
        summary = "{{ $labels.name }} on {{ $labels.instance }} has been failing for most of the last 30 minutes";
        duration = "5m";
      };
    }
  ];
}
