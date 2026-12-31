{ config, inputs, ... }:
let
  inherit (config.flake.dns.org.scottylabs) idp;
in
{
  flake.dns.org.scottylabs.infra-01.SECRETS.matterbridge.restartUnits = [ "matterbridge.service" ];

  flake.modules.nixos.scottylabs-infra-01 =
    { config, pkgs, ... }:

    let
      sync = {
        RemoteNickFormat = "{NICK}";
        PreserveThreading = true;
        Reactions = true;
        Pins = true;
        SyncTopic = true;
      };

      settings = (pkgs.formats.json { }).generate "matterbridge-settings.json" {
        general = {
          # Discord's limit per file
          MediaDownloadSize = 20 * 1024 * 1024;
          MessageStore = "/var/lib/matterbridge/messages.db";
          KeycloakURL = "https://${idp.FQDN}";
          KeycloakRealm = "scottylabs";
          KeycloakClientID = "matterbridge";
        };
        slack.scottylabs = sync;
        discord.scottylabs = sync // {
          Server = "ID:1353118209024331948";
          AutoWebhooks = true;
          QuoteDisable = true;
          ShowEmbeds = true;
          AllowMention = [ ];
          MessageSplitMaxCount = 25;
        };
      };

      configFile =
        pkgs.runCommand "matterbridge.json"
          {
            nativeBuildInputs = [
              pkgs.jq
              pkgs.yq-go
            ];
          }
          ''
            yq -o json '.' ${inputs.governance}/groups.yaml > groups.json
            yq -o json '.' ${inputs.governance}/channels.yaml ${inputs.governance}/teams/*.yaml |
              jq -s --slurpfile settings ${settings} --slurpfile groups groups.json '
                def gateway($role; $members): {
                  name: .slack,
                  enable: true,
                  inout: [
                    { account: "slack.scottylabs", channel: "ID:\(.slack)" },
                    {
                      account: "discord.scottylabs",
                      channel: "ID:\(.discord)",
                      options: { MentionRole: $role, MentionMembers: $members }
                    }
                  ]
                };

                $settings[0] + {
                  gateway: [
                    .[] | (.team?.name // null) as $team
                    | ([.. | objects | .leads[]?, .members[]?] | unique) as $members
                    | .. | objects | select(.slack and .discord)
                    | if $team then
                        gateway($team; $members)
                      elif .slug == "announcements" or .slug == "general" then
                        gateway("everyone"; [])
                      else
                        gateway($groups[0][.members // ""].discord_role // ""; [])
                      end
                  ]
                }
              ' > $out
          '';
    in
    {
      # TODO: https://github.com/NixOS/nixpkgs/pull/529989
      services.matterbridge.package = pkgs.matterbridge.overrideAttrs (old: {
        version = "1.26.1-unstable-2026-12-02";
        src = pkgs.fetchFromGitHub {
          owner = "matterbridge-org";
          repo = "matterbridge";
          rev = "4441f5a737053b0dd768334afe657e838b4aa2a1";
          hash = "sha256-eiHAU3tAZLV+LBMQZvxu6CdMYVrtOx8b6W3Yo5W3fGI=";
        };
        patches = (old.patches or [ ]) ++ [
          # TODO: https://github.com/matterbridge-org/matterbridge/pull/284
          (pkgs.fetchpatch {
            url = "https://github.com/matterbridge-org/matterbridge/compare/4441f5a737053b0dd768334afe657e838b4aa2a1...23dff62192db0228b0a2dce15d81e2d7744b2259.diff";
            hash = "sha256-9gvmffsJ0oaYHPmh/6uyavgSZb/wm9MvK6K6KrulTkw=";
          })
          # TODO: https://github.com/matterbridge-org/matterbridge/pull/283
          (pkgs.fetchpatch {
            url = "https://github.com/matterbridge-org/matterbridge/compare/7bf121bf12399d42b01ed52cbedbc8a19964bc87...862eb0e21e93e2a513a6afe3e3ac2aa6538f4b75.diff";
            hash = "sha256-ta1r0H4RlAz0KOUkFU1/hSx7tQ1K0vJdmE9hAMntAzE=";
          })
          # TODO: https://github.com/matterbridge-org/matterbridge/pull/288
          ./pr-288-slack-only.patch
          # TODO: upstream our patches to matterbridge
          ./custom/discord-text-and-files-in-one-message.patch
          ./custom/discord-split-long-messages.patch
          ./custom/discord-refused-usernames.patch
          ./custom/sync-threads.patch
          ./custom/sync-pins.patch
          ./custom/slack-text-to-markdown.patch
          ./custom/slack-gifs-and-bot-messages.patch
          ./custom/discord-mentions-and-embeds-to-text.patch
          ./custom/no-user-pings.patch
          ./custom/forwarded-messages.patch
          ./custom/slack-replies-also-sent-to-channel.patch
          ./custom/discord-everyone-to-slack-channel.patch
          ./custom/sync-topics.patch
          ./custom/sync-custom-emoji.patch
          ./custom/sync-files.patch
          ./custom/slack-large-files-as-links.patch
          ./custom/resume-after-restart.patch
          ./custom/slack-larger-avatars.patch
          ./custom/discord-show-new-photos.patch
          ./custom/sync-channel-links.patch
          ./custom/sync-deletions.patch
          ./custom/slack-join-public-channels.patch
          ./custom/slack-delete-own-join-messages.patch
          ./custom/discord-require-channel-access.patch
          ./custom/sync-mentions.patch
          ./custom/discord-thread-names.patch
        ];
        vendorHash = "sha256-OGL5HA1U35C6MXBXHDaTOcvr46f4tV/l9srhjPlJblQ=";
        tags = [ "goolm" ];
      });

      services.matterbridge = {
        enable = true;
        configPath = "${configFile}";
      };

      systemd.services.matterbridge = {
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        vault.environmentTemplate = ''
          {{ with secret "secret/data/infra/matterbridge-keycloak" }}MATTERBRIDGE_GENERAL_KEYCLOAKCLIENTSECRET={{ .Data.data.CLIENT_SECRET }}{{ end }}
        '';
        serviceConfig = {
          EnvironmentFile = [ config.sops.secrets.matterbridge.path ];
          StateDirectory = "matterbridge";
        };
      };
    };

  tofu.keycloak = {
    resource.keycloak_openid_client.matterbridge = {
      realm_id = "\${data.keycloak_realm.scottylabs.id}";
      client_id = "matterbridge";
      name = "Matterbridge";
      access_type = "CONFIDENTIAL";
      service_accounts_enabled = true;
      standard_flow_enabled = false;
      direct_access_grants_enabled = false;
    };

    resource.keycloak_openid_client_service_account_role.matterbridge = {
      realm_id = "\${data.keycloak_realm.scottylabs.id}";
      service_account_user_id = "\${keycloak_openid_client.matterbridge.service_account_user_id}";
      client_id = "\${data.keycloak_openid_client.scottylabs_realm_management.id}";
      role = "view-users";
    };

    resource.keycloak_openid_client_default_scopes.matterbridge = {
      realm_id = "\${data.keycloak_realm.scottylabs.id}";
      client_id = "\${keycloak_openid_client.matterbridge.id}";
      default_scopes = [
        "acr"
        "basic"
        "email"
        "kc-admin-api"
        "profile"
        "roles"
        "service_account"
        "web-origins"
      ];
    };

    resource.vault_kv_secret_v2.matterbridge_keycloak = {
      mount = "secret";
      name = "infra/matterbridge-keycloak";
      data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.matterbridge.client_secret })}";
    };
  };
}
