{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (config.flake) dns;

  projectTokens = {
    terranix-dns.zonePermissions = [
      "Zone Read"
      "DNS Write"
    ];

    terranix-hosts = {
      accountPermissions = [ "Cloudflare Tunnel Write" ];
      zonePermissions = [
        "Zone Read"
        "DNS Write"
        "Zone Settings Write"
      ];
    };

    terranix-mail = {
      accountPermissions = [ "Email Sending Write" ];
      zonePermissions = [
        "Zone Read"
        "DNS Write"
      ];
      zones = [
        "cmu.dev"
        "cmustudy.com"
        "scottylabs.org"
        "scottylabs.dev"
      ];
    };

    terranix-forgejo = {
      accountPermissions = [
        "Workers R2 Storage Write"
        "Workers Scripts Write"
        "Connectivity Directory Admin"
      ];
      zonePermissions = [
        "Zone Read"
        "DNS Write"
        "Zone Settings Write"
      ];
      zones = [ "cmu.dev" ];
    };

    terranix-headscale = {
      accountPermissions = [
        "Workers Scripts Write"
        "Connectivity Directory Admin"
      ];
      zonePermissions = [
        "Zone Read"
        "DNS Write"
        "Zone Settings Write"
      ];
      zones = [ "scottylabs.org" ];
    };

    terranix-backups.accountPermissions = [ "Workers R2 Storage Write" ];
  };

  readPermissions = map (lib.replaceStrings [ " Write" " Admin" ] [ " Read" " Read" ]);
in
{
  tofu.cloudflare-tokens = {
    # Manual token with only User API Tokens Edit
    credentials.cloudflare_tokens = {
      path = "tofu/cloudflare-tokens";
      readOnly = true;
    };
    provider.cloudflare.api_token = "\${ephemeral.vault_kv_secret_v2.cloudflare_tokens.data[\"TOKEN\"]}";

    cloudflare.tokens = {
      caddy = {
        zonePermissions = [
          "Zone Read"
          "DNS Write"
        ];
        hosts = lib.attrNames (
          lib.filterAttrs (_: host: host.config.scottylabs.caddy.dnsChallenge) inputs.self.nixosConfigurations
        );
      };

      smtp = {
        accountPermissions = [ "Email Sending Write" ];
        hosts = lib.attrNames (
          lib.filterAttrs (
            _: host:
            lib.any (
              service:
              lib.any (secret: secret.path == "cloudflare-smtp") (lib.attrValues service.vault.infraSecrets)
            ) (lib.attrValues host.config.systemd.services)
          ) inputs.self.nixosConfigurations
        );
      };

      kennel = {
        zonePermissions = [
          "Zone Read"
          "DNS Write"
        ];
        hosts = [ dns.org.scottylabs.kennel.HOST ];
      };

      forgejo-backups = {
        bucketPermissions = [ "Workers R2 Storage Bucket Item Write" ];
        buckets = [ "forgejo-backups" ];
        hosts = [ dns.dev.cmu.git.HOST ];
      };
    }
    // projectTokens
    # Used by plans
    // lib.mapAttrs' (
      name: token:
      lib.nameValuePair "${name}-read" (
        token
        // {
          accountPermissions = readPermissions (token.accountPermissions or [ ]);
          zonePermissions = readPermissions (token.zonePermissions or [ ]);
        }
      )
    ) projectTokens
    // lib.mapAttrs' (
      id: host:
      lib.nameValuePair "backups-${id}" {
        bucketPermissions = [ "Workers R2 Storage Bucket Item Write" ];
        buckets = [ host.config.scottylabs.backup.bucket ];
        hosts = [ id ];
      }
    ) (lib.filterAttrs (_: host: host.config.scottylabs.backup.enable) inputs.self.nixosConfigurations);
  };
}
