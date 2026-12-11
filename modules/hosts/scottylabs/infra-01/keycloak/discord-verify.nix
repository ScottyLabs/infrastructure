let
  realm = "\${data.keycloak_realm.scottylabs.id}";
  admin = "keycloak_openid_client.discord_verify_admin";

  profiles = [
    "dev"
    "preview"
    "staging"
    "prod"
  ];
  secrets = {
    KEYCLOAK_ADMIN_CLIENT_ID = "${admin}.client_id";
    KEYCLOAK_ADMIN_CLIENT_SECRET = "${admin}.client_secret";
  };
in
{
  perSystem = _: {
    terranix.terranixConfigurations.keycloak.modules = [
      {
        # Keycloak's resource server for admin permissions
        data.keycloak_openid_client.admin_permissions = {
          realm_id = realm;
          client_id = "admin-permissions";
        };

        # Tells discord-verify when a Discord link is removed
        resource.keycloak_realm_events.scottylabs.events_listeners = [ "ext-event-webhook" ];

        # Admin API client for reading users and removing Discord links
        resource.keycloak_openid_client.discord_verify_admin = {
          realm_id = realm;
          client_id = "discord-verify-admin";
          name = "discord-verify-admin";
          access_type = "CONFIDENTIAL";
          standard_flow_enabled = false;
          direct_access_grants_enabled = false;
          service_accounts_enabled = true;
          valid_redirect_uris = [ ];
          web_origins = [ ];
        };

        resource.keycloak_openid_client_default_scopes.discord_verify_admin = {
          realm_id = realm;
          client_id = "\${${admin}.id}";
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

        resource.keycloak_openid_client_client_policy.discord_verify_admin = {
          realm_id = realm;
          resource_server_id = "\${data.keycloak_openid_client.admin_permissions.id}";
          name = "discord-verify-admin";
          clients = [ "\${${admin}.id}" ];
          decision_strategy = "UNANIMOUS";
          logic = "POSITIVE";
        };

        resource.keycloak_users_admin_permissions.discord_verify_admin = {
          realm_id = realm;
          name = "discord-verify-admin-users";
          scopes = [
            "view"
            "manage"
          ];
          policies = [ "\${keycloak_openid_client_client_policy.discord_verify_admin.id}" ];
        };

        resource.vault_kv_secret_v2 = builtins.listToAttrs (
          builtins.concatMap (
            profile:
            builtins.attrValues (
              builtins.mapAttrs (var: value: {
                name = "discord_verify_${profile}_${var}";
                value = {
                  mount = "secret";
                  name = "secretspec/discord-verify/${profile}/${var}";
                  data_json = "\${jsonencode({ value = ${value} })}";
                };
              }) secrets
            )
          ) profiles
        );
      }
    ];
  };
}
