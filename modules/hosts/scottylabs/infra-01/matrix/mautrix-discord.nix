{ data, ... }:
{
  flake.modules.nixos.scottylabs-infra-01-mautrix-discord =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      cfg = config.scottylabs.matrix;
      bridge = cfg.bridges.discord;
      # ScottyLabs fork, vendored bridge v1 + mautrix-go v0.28.0
      forkSrc = pkgs.fetchFromGitHub {
        owner = "thesuperRL";
        repo = "mautrix-discord";
        rev = "1d07ead6380f26e537b733f66656ce869634885d";
        hash = "sha256-s6BlL6FTLPyjppRTMlVbuM9mLYdCS+d3eSHLz3xG0zs=";
      };
      mautrixDiscord = pkgs.mautrix-discord.overrideAttrs (_old: {
        src = forkSrc;
        version = "0.7.6";
        doInstallCheck = false;
        vendorHash = null;
        goModules = null;
        # Deps vendored in-tree by the fork
      });
      bridgePermissions = {
        "*" = "user";
        "${cfg.domain}" = "user";
      }
      // lib.listToAttrs (
        map (uid: {
          name = uid;
          value = "admin";
        }) bridge.adminUsers
      );
    in
    {
      options.scottylabs.matrix.bridges.discord = {
        enable = lib.mkEnableOption "mautrix-discord bridge";

        environmentFile = lib.mkOption {
          type = lib.types.path;
          description = ''
            Path to env file containing DOUBLE_PUPPET_SECRET, AVATAR_PROXY_KEY
            (for relay webhook profile pictures), and DISCORD_RELAY_LOGIN_ID
            (for thread creation and relay operations).
          '';
        };

        adminUsers = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Matrix user IDs granted bridge admin permissions.";
        };

        relay.enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = ''
            Enable mautrix-discord relay. Required for thread creation (webhooks cannot
            start Discord threads). The relay login must be a Discord bot, from
            `login-token bot`; personal accounts are never used to create threads.
          '';
        };

        relayLoginId = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = ''
            Optional override for bridge.relay.default_relays. If null, uses
            DISCORD_RELAY_LOGIN_ID from environmentFile (substituted by envsubst).
          '';
        };
      };

      config = lib.mkIf (cfg.enable && bridge.enable) {
        services.mautrix-discord = {
          enable = true;
          package = mautrixDiscord;
          inherit (bridge) environmentFile;
          settings = {
            homeserver = {
              address = "http://127.0.0.1:${toString data.ports.synapse.http}";
              inherit (cfg) domain;
            };
            appservice = {
              port = data.ports.mautrix.discord;
              database = {
                type = "postgres";
                uri = "postgresql:///mautrix-discord?host=/run/postgresql";
              };
              bot = {
                username = "discord";
                displayname = "Discord Bridge";
              };
            };
            bridge = {
              # Ghost display names for relay formatting on mautrix-slack
              displayname_template = "{{if .Webhook}}Webhook{{else}}{{or .GlobalName .Username}}{{if .Bot}} (bot){{end}}{{end}}";
              double_puppet_server_map = {
                "${cfg.domain}" = "https://${cfg.matrixDomain}";
              };
              login_shared_secret_map = {
                "${cfg.domain}" = "$DOUBLE_PUPPET_SECRET";
              };
              delete_portal_on_channel_delete = true;
              # Portal rooms hold only ghosts and the bridge bot
              restricted_rooms = false;
              # Public base URL for the bridge
              public_address = "https://${cfg.matrixDomain}";
              avatar_proxy_key = "$AVATAR_PROXY_KEY";
              enable_webhook_avatars = true;
              autojoin_thread_on_open = true;
              encryption = {
                allow = true;
                default = true;
                allow_key_sharing = true;
                pickle_key = "generate";
              };
              relay =
                if !bridge.relay.enable then
                  {
                    enabled = false;
                    admin_only = false;
                  }
                else
                  {
                    enabled = true;
                    admin_only = false;
                    default_relays =
                      if bridge.relayLoginId != null then [ bridge.relayLoginId ] else [ "$DISCORD_RELAY_LOGIN_ID" ];
                  };
              permissions = bridgePermissions;
            };
          };
        };

        scottylabs.postgresql.databases = [ "mautrix-discord" ];

        systemd.services.mautrix-discord = {
          wants = [ "postgresql.target" ];
          after = [ "postgresql.target" ];
        };
      };
    };
}
