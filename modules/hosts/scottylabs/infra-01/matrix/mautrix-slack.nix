{ bridgePermissions, config, ... }:
let
  inherit (config.flake.dns.org) doggylabs;
  inherit (doggylabs) matrix;
in
{
  flake.modules.nixos.scottylabs-infra-01 =
    {
      config,
      lib,
      pkgs,
      ...
    }:

    let
      # ScottyLabs fork with relay, bridge identity, governance mirroring, reaction summaries on v0.2605.0
      forkSrc = pkgs.fetchFromGitHub {
        owner = "thesuperRL";
        repo = "mautrix-slack";
        rev = "e0e2282573e025facc5a5c776ba3ed05cf1c3a79";
        hash = "sha256-yVjgT17T4Eclj6SKDqN+yNGliwF8KhvVuyHsyTrmGWU=";
      };
      slackPackage = pkgs.mautrix-slack.overrideAttrs (old: {
        src = forkSrc;
        version = "26.05";
        doInstallCheck = false;
        # Build goModules from the fork's go.mod
        goModules = old.goModules.overrideAttrs {
          src = forkSrc;
          outputHash = "sha256-J1Rk6JqL4Chky59ljwJOf4GgaLU/SNyq8TSACPqbbW8=";
        };
      });
      bridgePublicURL = "https://${matrix.FQDN}";
      # Relay display name from the per-message profile
      relayDisplayName = "{{ or .PerMessageProfile.Displayname .Displayname }}";
      # Relay templates receive .Content
      # Unlinked mentions render as [Name], Keycloak-linked users get cross-platform pings
      relayMentionPrefix = "";
    in
    {
      assertions = [
        {
          assertion = lib.versionAtLeast slackPackage.version "26.04";
          message = "mautrix-slack >= 26.04 is required for !slack bridge (plumbing into Discord portals). Update nixpkgs (tack update nixpkgs).";
        }
      ];

      services.mautrix-slack = {
        package = slackPackage;
        environmentFile = config.sops.secrets.double-puppet-env-slack.path;
        settings = {
          homeserver = {
            address = "http://${matrix.PROXY.address}";
            domain = doggylabs.FQDN;
          };
          database = {
            type = "postgres";
            uri = "postgresql:///mautrix-slack?host=/run/postgresql";
          };
          appservice = {
            hostname = "127.0.0.1";
            port = 29335;
            public_address = bridgePublicURL;
            bot = {
              username = "slack";
              displayname = "Slack Bridge";
            };
          };
          public_media = {
            enabled = true;
            signing_key = "$PUBLIC_MEDIA_SIGNING_KEY";
            # Relays Discord attachments from encrypted rooms
            use_database = true;
          };
          bridge = {
            custom_emoji_reactions = true;
            # Lets users without a Slack login reach Slack
            relay = {
              enabled = true;
              admin_only = false;
              prefer_default = true;
              # Must come from `login app`, not `login token`
              default_relays = [ "$SLACK_RELAY_LOGIN_ID" ];
              # displayname_format and icon_url show the Discord sender on Slack
              # PerMessageProfileRelay keeps Discord markdown as Slack rich text
              displayname_format = relayDisplayName;
              message_formats = {
                "m.text" = "${relayMentionPrefix}{{ .Message }}";
                "m.notice" = "${relayMentionPrefix}{{ .Message }}";
                "m.emote" = "${relayMentionPrefix}* {{ .Message }}";
                # Discord GIF embeds store the page URL in Body for Slack unfurl
                "m.file" = "sent a file{{ if .Caption }}: {{ .Caption }}{{ end }}";
                "m.image" = "{{ .Content.Body }}";
                "m.audio" = "sent an audio file{{ if .Caption }}: {{ .Caption }}{{ end }}";
                "m.video" = "{{ .Content.Body }}";
                "m.location" = "sent a location{{ if .Caption }}: {{ .Caption }}{{ end }}";
              };
            };
            permissions = bridgePermissions;
          };
          # Encryption is configured at top level
          double_puppet = {
            secrets = {
              ${doggylabs.FQDN} = "as_token:$DOUBLE_PUPPET_SECRET";
            };
          };
          # Encryption key comes from the environment file
          encryption = {
            allow = true;
            default = true;
            allow_key_sharing = true;
            pickle_key = "$ENCRYPTION_PICKLE_KEY";
            self_sign = true;
          };
        };
      };

      scottylabs.postgresql.databases = [ "mautrix-slack" ];

      systemd.services.mautrix-slack = {
        wants = [ "postgresql.target" ];
        after = [ "postgresql.target" ];
      };
    };
}
