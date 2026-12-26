{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) garage;
in
{
  flake.modules.terranix.garage = {
    terraform.required_providers.garage = {
      source = "registry.terraform.io/jkossis/garage";
      version = "~> 1.0";
    };

    credentials.garage = {
      path = "tofu/garage";
      readOnly = true;
    };

    provider.garage = {
      endpoint = "http://${garage.PROXY.address}";
      token = "\${ephemeral.vault_kv_secret_v2.garage.data[\"TOKEN\"]}";
    };
  };
}
