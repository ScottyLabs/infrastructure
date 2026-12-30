{
  flake.modules.nixos.forgejo =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:

    let
      cfg = config.scottylabs.forgejo;
      inherit (config.services.forgejo) customDir stateDir;
      indexDir = "${stateDir}/data/indexers";

      btrfs = lib.getExe' pkgs.btrfs-progs "btrfs";
      systemctl = lib.getExe' config.systemd.package "systemctl";
      backupSnapshot = "/mnt/btrfs-root/.snapshots/forgejo-backup";
      deleteSnapshot = ''
        if [ -e ${backupSnapshot} ]; then
          ${btrfs} subvolume delete ${backupSnapshot}
        fi
      '';

      public = pkgs.linkFarm "forgejo-public" cfg.public;

      lix = "${inputs.nix-forgejo}/blobs/lix-theme";
      catppuccin = inputs.catppuccin.packages.${pkgs.stdenv.hostPlatform.system}.gitea;

      themes = {
        lix-auto = {
          label = "Lix (follow system theme)";
          dir = lix;
        };
        lix-light = {
          label = "Lix light";
          dir = lix;
        };
        lix-dark = {
          label = "Lix dark";
          dir = lix;
        };
        catppuccin-mocha-mauve = {
          label = "Catppuccin Mocha (dark)";
          dir = catppuccin;
        };
        catppuccin-latte-mauve = {
          label = "Catppuccin Latte (light)";
          dir = catppuccin;
        };
      };

      labels = pkgs.writeText "theme-labels.json" (
        builtins.toJSON (
          lib.mapAttrs' (name: theme: lib.nameValuePair "themes.names.${name}" theme.label) themes
        )
      );

      options = pkgs.linkFarm "forgejo-options" {
        "locale_next/locale_en-US.json" =
          pkgs.runCommand "locale_en-US.json" { nativeBuildInputs = [ pkgs.jq ]; }
            ''
              jq -s add ${config.services.forgejo.package.src}/options/locale_next/locale_en-US.json ${labels} > $out
            '';
      };
    in
    {
      options.scottylabs.forgejo = {
        public = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = { };
          description = "Files in Forgejo's public folder";
        };
      };

      config = {
        services.forgejo = {
          enable = true;
          package = pkgs.forgejo;
          lfs.enable = true;

          database = {
            type = "postgres";
            createDatabase = false;
            socket = "/run/postgresql";
            name = "forgejo";
            user = "forgejo";
          };

          settings = {
            repository = {
              DEFAULT_BRANCH = "main";
              DEFAULT_PRIVATE = "public";
              DEFAULT_PUSH_CREATE_PRIVATE = false;
              ENABLE_PUSH_CREATE_USER = true;
              ENABLE_PUSH_CREATE_ORG = true;
              # Stop crawlers from filling Garage with archives
              DISABLE_DOWNLOAD_SOURCE_ARCHIVES = true;
            };

            # Code search
            indexer = {
              REPO_INDEXER_ENABLED = true;
              REPO_INDEXER_TYPE = "bleve";
              REPO_INDEXER_PATH = "${indexDir}/repos.bleve";
              # Omit forks
              REPO_INDEXER_REPO_TYPES = "sources,mirrors,templates";
              REPO_INDEXER_EXCLUDE = lib.concatStringsSep "," [
                "**.lock" # cargo, uv, deno, bun, nix flakes, devenv, yarn
                "**package-lock.json"
                "**pnpm-lock.yaml"
                "**pins.lock.json" # tack
              ];
            };

            # Accounts only come from CMU logins
            service = {
              DISABLE_REGISTRATION = false;
              ALLOW_ONLY_EXTERNAL_REGISTRATION = true;
              SHOW_REGISTRATION_BUTTON = false;
              ENABLE_INTERNAL_SIGNIN = false;
              ENABLE_NOTIFY_MAIL = true;
            };

            openid.ENABLE_OPENID_SIGNIN = false;

            session.COOKIE_SECURE = true;

            ui = {
              DEFAULT_THEME = "lix-auto";
              THEMES = lib.concatStringsSep "," (
                lib.attrNames themes
                ++ [
                  "forgejo-auto"
                  "forgejo-light"
                  "forgejo-dark"
                  "gitea-auto"
                  "gitea-light"
                  "gitea-dark"
                  "forgejo-auto-deuteranopia-protanopia"
                  "forgejo-light-deuteranopia-protanopia"
                  "forgejo-dark-deuteranopia-protanopia"
                  "forgejo-auto-tritanopia"
                  "forgejo-light-tritanopia"
                  "forgejo-dark-tritanopia"
                ]
              );
            };

            actions.ENABLED = true;
            # Leave Postgres connections for other services
            database.MAX_OPEN_CONNS = 50;
            metrics.ENABLED = true;
          };
        };

        # Keep out of btrbk snapshots
        disko.devices.disk.main.content.partitions.root.content.subvolumes = {
          "@forgejo-indexers" = {
            mountpoint = indexDir;
            mountOptions = [
              "compress=zstd"
              "noatime"
            ];
          };
        };

        # Let Forgejo finish starting before a missed backup runs at boot
        systemd.services.restic-backups-git.after = [ "forgejo.service" ];

        services.restic.backups.git = {
          backupPrepareCommand = ''
            #!${pkgs.runtimeShell}
            set -eu
            ${deleteSnapshot}
            trap '${systemctl} start --no-block forgejo.service' EXIT
            ${systemctl} stop forgejo.service
            ${btrfs} subvolume snapshot -r /mnt/btrfs-root/@ ${backupSnapshot}
          '';
          backupCleanupCommand = ''
            #!${pkgs.runtimeShell}
            set -eu
            ${deleteSnapshot}
          '';
        };

        scottylabs = {
          forgejo.public = lib.mapAttrs' (
            name: theme: lib.nameValuePair "assets/css/theme-${name}.css" "${theme.dir}/theme-${name}.css"
          ) themes;

          # Postgres and Garage are backed up separately
          backup.paths.git = {
            paths = [ "${backupSnapshot}${stateDir}" ];
            exclude = map (dir: "${backupSnapshot}${stateDir}/${dir}") [
              "data/tmp"
              "log"
            ];
            timerConfig = {
              OnCalendar = "*-*-* 04,16:31:00";
              Persistent = true;
            };
          };

          postgresql.databases = [ "forgejo" ];
        };

        systemd.tmpfiles.rules = [
          "d ${indexDir} 0750 forgejo forgejo -"
          "L+ ${customDir}/public - - - - ${public}"
          "L+ ${customDir}/options - - - - ${options}"
        ];

        systemd.services.forgejo = {
          restartTriggers = [
            public
            options
          ];
          # Start forgejo only once the index subvolume is mounted
          unitConfig.RequiresMountsFor = [ indexDir ];

          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
        };
      };
    };
}
