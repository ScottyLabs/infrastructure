{ inputs, ... }:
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
            yq -o json '.' ${inputs.governance}/channels.yaml ${inputs.governance}/teams/*.yaml |
              jq -s --slurpfile settings ${settings} '
                $settings[0] + {
                  gateway: [
                    .. | objects | select(.slack and .discord) | {
                      name: .slack,
                      enable: true,
                      inout: [
                        { account: "slack.scottylabs", channel: "ID:\(.slack)" },
                        { account: "discord.scottylabs", channel: "ID:\(.discord)" }
                      ]
                    }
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
        serviceConfig = {
          EnvironmentFile = config.sops.secrets.matterbridge.path;
          StateDirectory = "matterbridge";
        };
      };
    };
}
