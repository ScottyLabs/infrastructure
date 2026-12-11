let
  linkingEvents = [
    "IDENTITY_PROVIDER_LINK_ACCOUNT"
    "FEDERATED_IDENTITY_LINK"
    "FEDERATED_IDENTITY_OVERRIDE_LINK"
    "REMOVE_FEDERATED_IDENTITY"
    "CLIENT_INITIATED_ACCOUNT_LINKING"
  ];
  signInEvents = [
    "LOGIN"
    "LOGOUT"
    "IDENTITY_PROVIDER_FIRST_LOGIN"
  ];
  accountEvents = [
    "REGISTER"
    "UPDATE_PROFILE"
    "UPDATE_EMAIL"
    "VERIFY_EMAIL"
    "DELETE_ACCOUNT"
    "IMPERSONATE"
    "GRANT_CONSENT"
    "UPDATE_CONSENT"
    "REVOKE_GRANT"
  ];
in
{
  perSystem = _: {
    terranix.terranixConfigurations.keycloak.modules = [
      {
        resource.keycloak_realm.scottylabs = {
          realm = "scottylabs";
          display_name = "ScottyLabs";
          login_theme = "terrier";
          remember_me = true;
          default_signature_algorithm = "RS256";

          sso_session_idle_timeout = "24h";
          sso_session_max_lifespan = "168h";
          offline_session_idle_timeout = "720h";
          offline_session_max_lifespan = "1440h";
          offline_session_max_lifespan_enabled = false;
          access_token_lifespan = "5m";
          admin_permissions_enabled = true;

          smtp_server = {
            host = "smtp.mx.cloudflare.net";
            port = "465";
            ssl = true;
            starttls = false;
            from = "noreply@scottylabs.org";
            from_display_name = "ScottyLabs Accounts";
            auth = {
              username = "api_token";
              # Resolved by Keycloak's file vault from the scottylabs_smtp credential
              password = "$\${vault.smtp}";
            };
          };
        };

        resource.keycloak_realm_events.scottylabs = {
          realm_id = "\${keycloak_realm.scottylabs.id}";
          events_listeners = [ "jboss-logging" ];
          events_enabled = true;
          events_expiration = (import ../../../../../data/retention.nix).logs * 24 * 60 * 60;
          enabled_event_types =
            linkingEvents
            ++ signInEvents
            ++ accountEvents
            # Upstream login failures
            ++ map (event: "${event}_ERROR") (linkingEvents ++ signInEvents ++ [ "IDENTITY_PROVIDER_LOGIN" ]);
          admin_events_enabled = true;
        };
      }
    ];
  };
}
