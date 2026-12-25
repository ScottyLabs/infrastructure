{
  flake.modules.terranix.keycloak = {
    terraform.required_providers.keycloak = {
      source = "keycloak/keycloak";
      version = "~> 5.12";
    };

    ephemeral.vault_kv_secret_v2.keycloak = {
      mount = "secret";
      name = "infra/keycloak-terranix";
    };

    provider.keycloak = {
      client_id = "\${ephemeral.vault_kv_secret_v2.keycloak.data[\"CLIENT_ID\"]}";
      client_secret = "\${ephemeral.vault_kv_secret_v2.keycloak.data[\"CLIENT_SECRET\"]}";
      url = "https://idp.scottylabs.org";
    };

    data.keycloak_realm.scottylabs.realm = "scottylabs";
  };
}
