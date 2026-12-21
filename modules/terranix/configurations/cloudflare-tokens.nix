{
  config,
  inputs,
  lib,
  ...
}:
{
  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.cloudflare-tokens = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/cloudflare-tokens.tfstate";

            # Manual token with only User API Tokens Edit
            variable.cloudflare_tokens_api_token.sensitive = true;
            provider.cloudflare.api_token = "\${var.cloudflare_tokens_api_token}";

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
                hosts = [ "scottylabs-deploy-01" ];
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

              forgejo-backups = {
                bucketPermissions = [ "Workers R2 Storage Bucket Item Write" ];
                buckets = [ "forgejo-backups" ];
                hosts = [ "scottylabs-infra-01" ];
              };

              terranix-backups.accountPermissions = [ "Workers R2 Storage Write" ];
            }
            // lib.mapAttrs' (
              id: host:
              lib.nameValuePair "backups-${id}" {
                bucketPermissions = [ "Workers R2 Storage Bucket Item Write" ];
                buckets = [ host.config.scottylabs.backup.bucket ];
                hosts = [ id ];
              }
            ) (lib.filterAttrs (_: host: host.config.scottylabs.backup.enable) inputs.self.nixosConfigurations);
          }
        ];
      };
    };
}
