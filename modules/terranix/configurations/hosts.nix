{
  config,
  data,
  inputs,
  lib,
  ...
}:
{
  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.hosts = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/hosts.tfstate";
            cloudflare.token = "terranix-hosts";

            terraform.required_providers.porkbun = {
              source = "jianyuan/porkbun";
              version = "~> 0.4.0";
            };

            dns =
              let
                inherit (data) zones;
                record = kind: id: host: {
                  name = host.config.networking.hostName;
                  zone = host.config.scottylabs.domain;
                  target = host.config.scottylabs.ipAddress;
                  type = "A";
                  comment = "${kind} host ${id}";
                };
              in
              lib.filterAttrs (_: e: zones ? ${e.zone}) (
                lib.mapAttrs (record "NixOS") inputs.self.nixosConfigurations
                // lib.mapAttrs (record "darwin") inputs.self.darwinConfigurations
              );

            resource.cloudflare_zone_setting.always_use_https = {
              for_each = lib.mapAttrs' (_: id: lib.nameValuePair id id) data.zones;
              zone_id = "\${each.value}";
              setting_id = "always_use_https";
              value = "on";
            };

            resource.cloudflare_zone_setting.min_tls_version = {
              for_each = lib.mapAttrs' (_: id: lib.nameValuePair id id) data.zones;
              zone_id = "\${each.value}";
              setting_id = "min_tls_version";
              value = "1.3";
            };

            resource.cloudflare_zone_setting.http3 = {
              for_each = lib.mapAttrs' (_: id: lib.nameValuePair id id) data.zones;
              zone_id = "\${each.value}";
              setting_id = "http3";
              value = "on";
            };

            # the .do tld is unsigned
            resource.cloudflare_zone_dnssec.this = {
              for_each = lib.removeAttrs data.zones [ "cmu.do" ];
              zone_id = "\${each.value}";
              status = "active";
            };

            resource.porkbun_dnssec_record.this = {
              for_each = "\${cloudflare_zone_dnssec.this}";
              domain = "\${each.key}";
              key_tag = "\${tostring(each.value.key_tag)}";
              alg = "\${each.value.algorithm}";
              digest_type = "\${each.value.digest_type}";
              digest = "\${each.value.digest}";
            };
          }
        ];
      };
    };
}
