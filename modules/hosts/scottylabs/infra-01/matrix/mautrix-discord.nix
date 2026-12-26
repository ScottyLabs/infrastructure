{ bridgePermissions, config, ... }:
let
  inherit (config.flake.dns.org) doggylabs;
  inherit (doggylabs) matrix;
in
{
  flake.modules.nixos.scottylabs-infra-01 =
    { config, pkgs, ... }:

    let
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
    in
    {
      services.mautrix-discord = {
        enable = true;
        package = mautrixDiscord;
        environmentFile = config.sops.secrets.double-puppet-env.path;
        settings = {
          homeserver = {
            address = "http://${matrix.PROXY.address}";
            domain = doggylabs.FQDN;
          };
          appservice = {
            port = 29334;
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
              ${doggylabs.FQDN} = "https://${matrix.FQDN}";
            };
            login_shared_secret_map = {
              ${doggylabs.FQDN} = "$DOUBLE_PUPPET_SECRET";
            };
            delete_portal_on_channel_delete = true;
            # Portal rooms hold only ghosts and the bridge bot
            restricted_rooms = false;
            # Public base URL for the bridge
            public_address = "https://${matrix.FQDN}";
            avatar_proxy_key = "$AVATAR_PROXY_KEY";
            enable_webhook_avatars = true;
            autojoin_thread_on_open = true;
            encryption = {
              allow = true;
              default = true;
              allow_key_sharing = true;
              pickle_key = "generate";
            };
            # Webhooks can't start threads, needs a bot from `login-token bot`
            relay = {
              enabled = true;
              admin_only = false;
              default_relays = [ "@reconciler:doggylabs.org" ];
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
}
