{ config, ... }:
let
  inherit (config.flake.dns.org.scottylabs) idp;
in
{
  flake.modules.terranix.keycloak = {
    terraform.required_providers.keycloak = {
      source = "keycloak/keycloak";
      version = "~> 5.12";
    };

    credentials.keycloak = {
      path = "infra/keycloak-terranix";
      readOnly = true;
    };

    provider.keycloak = {
      client_id = "\${ephemeral.vault_kv_secret_v2.keycloak.data[\"CLIENT_ID\"]}";
      client_secret = "\${ephemeral.vault_kv_secret_v2.keycloak.data[\"CLIENT_SECRET\"]}";
      url = "https://${idp.FQDN}";
    };

    data.keycloak_realm.scottylabs.realm = "scottylabs";
  };
}
