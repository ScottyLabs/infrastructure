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

    variable.garage_admin_token.sensitive = true;

    provider.garage = {
      endpoint = "http://${garage.PROXY.address}";
      token = "\${var.garage_admin_token}";
    };
  };
}
