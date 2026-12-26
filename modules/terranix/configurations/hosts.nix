{ config, lib, ... }:
let
  inherit (config.dns) hosts zones;
in
{
  tofu.hosts = {
    cloudflare.token = "terranix-hosts";

    terraform.required_providers.porkbun = {
      source = "jianyuan/porkbun";
      version = "~> 0.4.0";
    };

    credentials.porkbun = {
      path = "tofu/porkbun";
      readOnly = true;
    };
    provider.porkbun = {
      api_key = "\${ephemeral.vault_kv_secret_v2.porkbun.data[\"API_KEY\"]}";
      secret_key = "\${ephemeral.vault_kv_secret_v2.porkbun.data[\"SECRET_KEY\"]}";
    };

    dns = lib.mapAttrs (id: host: {
      inherit (host.SYSTEM) name;
      zone = host.APEX;
      target = host.A;
      type = "A";
      comment = "${if host.SYSTEM.isDarwin then "darwin" else "NixOS"} host ${id}";
    }) (lib.filterAttrs (_: host: host.APEX != null) hosts);

    resource.cloudflare_zone_setting.always_use_https = {
      for_each = lib.mapAttrs' (_: id: lib.nameValuePair id id) zones;
      zone_id = "\${each.value}";
      setting_id = "always_use_https";
      value = "on";
    };

    resource.cloudflare_zone_setting.min_tls_version = {
      for_each = lib.mapAttrs' (_: id: lib.nameValuePair id id) zones;
      zone_id = "\${each.value}";
      setting_id = "min_tls_version";
      value = "1.3";
    };

    resource.cloudflare_zone_setting.http3 = {
      for_each = lib.mapAttrs' (_: id: lib.nameValuePair id id) zones;
      zone_id = "\${each.value}";
      setting_id = "http3";
      value = "on";
    };

    # the .do tld is unsigned
    resource.cloudflare_zone_dnssec.this = {
      for_each = lib.removeAttrs zones [ "cmu.do" ];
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
  };
}
