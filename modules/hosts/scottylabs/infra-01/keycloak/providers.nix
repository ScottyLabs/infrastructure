let
  # CMU Entra tenant
  cmuEntra = "https://login.microsoftonline.com/e36ee38f-91b8-4dca-9b13-caa5360c9714";

  # claim -> user attribute importer for an OIDC IdP
  oidcMapper = alias: attr: claim: {
    realm = "\${data.keycloak_realm.scottylabs.id}";
    name = attr;
    identity_provider_alias = alias;
    identity_provider_mapper = "oidc-user-attribute-idp-mapper";
    extra_config = {
      inherit claim;
      "user.attribute" = attr;
      syncMode = "FORCE";
    };
  };

  # stock oidc mapper isn't compatible with the apple provider
  appleMapper =
    attr: claim:
    oidcMapper "\${keycloak_oidc_identity_provider.apple.alias}" attr claim
    // {
      identity_provider_mapper = "apple-user-attribute-mapper";
    };

  oidcIdp =
    args:
    {
      realm = "\${data.keycloak_realm.scottylabs.id}";
      link_only = true;
      hide_on_login_page = true;
      store_token = true;
      sync_mode = "IMPORT";
      validate_signature = true;
      extra_config.clientAuthMethod = "client_secret_post";
    }
    // args;

  # Forgejo instance as an OIDC IdP
  forgejoIdp =
    { base, ... }@args:
    oidcIdp (
      removeAttrs args [ "base" ]
      // {
        authorization_url = "${base}/login/oauth/authorize";
        token_url = "${base}/login/oauth/access_token";
        user_info_url = "${base}/login/oauth/userinfo";
        jwks_url = "${base}/login/oauth/keys";
        issuer = base;
      }
    );
in
{
  perSystem = _: {
    terranix.terranixConfigurations.keycloak.modules = [
      {
        data.vault_kv_secret_v2.keycloak_idp = {
          mount = "secret";
          name = "infra/keycloak-idp";
        };

        ephemeral.vault_kv_secret_v2.keycloak_idp = {
          mount = "secret";
          name = "infra/keycloak-idp";
        };

        ephemeral.vault_kv_secret_v2.forgejo_idp = {
          mount = "secret";
          name = "infra/forgejo-idp";
        };

        resource.keycloak_oidc_identity_provider.slack = oidcIdp {
          alias = "slack";
          display_name = "Slack";
          gui_order = "4";
          client_id = "3505580336.8910681007893";
          client_secret_wo = "\${ephemeral.vault_kv_secret_v2.keycloak_idp.data[\"SLACK_CLIENT_SECRET\"]}";
          client_secret_wo_version = 1;
          authorization_url = "https://slack.com/openid/connect/authorize";
          token_url = "https://slack.com/api/openid.connect.token";
          user_info_url = "https://slack.com/api/openid.connect.userInfo";
          jwks_url = "https://slack.com/openid/connect/keys";
          issuer = "https://slack.com";
        };

        resource.keycloak_oidc_google_identity_provider.google = {
          realm = "\${data.keycloak_realm.scottylabs.id}";
          gui_order = "3";
          link_only = true;
          hide_on_login_page = true;
          store_token = true;
          sync_mode = "IMPORT";
          default_scopes = "openid profile email";
          client_id = "193590704321-04lnrs4bkqn7jmpva58g4utnqao7bgio.apps.googleusercontent.com";
          # TODO: https://github.com/keycloak/terraform-provider-keycloak/issues/1601
          # TODO: https://github.com/keycloak/terraform-provider-keycloak/pull/1838
          client_secret = "\${data.vault_kv_secret_v2.keycloak_idp.data[\"GOOGLE_CLIENT_SECRET\"]}";
        };

        resource.keycloak_oidc_identity_provider.apple = {
          realm = "\${data.keycloak_realm.scottylabs.id}";
          provider_id = "apple";
          alias = "apple";
          display_name = "Apple";
          gui_order = "5";
          link_only = true;
          hide_on_login_page = true;
          store_token = false;
          sync_mode = "IMPORT";
          authorization_url = "https://appleid.apple.com/auth/authorize?response_mode=form_post";
          token_url = "https://appleid.apple.com/auth/token";
          jwks_url = "https://appleid.apple.com/auth/keys";
          issuer = "https://appleid.apple.com";
          validate_signature = true;
          # plugin's default, Keycloak prepends `openid`
          default_scopes = "name%20email";
          client_id = "org.scottylabs.idp.web";
          client_secret_wo = "\${ephemeral.vault_kv_secret_v2.keycloak_idp.data[\"APPLE_PRIVATE_KEY\"]}";
          client_secret_wo_version = 1;
          extra_config = {
            teamId = "FZJR627CZ7";
            keyId = "FZGUYK8GQA";
          };
        };

        resource.keycloak_oidc_identity_provider.cmu_git = forgejoIdp {
          alias = "cmu-dev";
          display_name = "cmu.dev";
          gui_order = "1";
          base = "https://git.cmu.dev";
          client_id = "f6889b2d-f221-463b-806e-401d21de6457";
          client_secret_wo = "\${ephemeral.vault_kv_secret_v2.forgejo_idp.data[\"CLIENT_SECRET\"]}";
          client_secret_wo_version = 1;
          default_scopes = "openid profile email";
        };

        resource.keycloak_authentication_flow.ldap_users_only = {
          realm_id = "\${data.keycloak_realm.scottylabs.id}";
          alias = "LDAP users only";
          description = "Link a brokered login to its existing LDAP user";
        };

        resource.keycloak_authentication_execution.ldap_users_only_detect = {
          realm_id = "\${data.keycloak_realm.scottylabs.id}";
          parent_flow_alias = "\${keycloak_authentication_flow.ldap_users_only.alias}";
          authenticator = "idp-detect-existing-broker-user";
          requirement = "REQUIRED";
          priority = 10;
        };

        resource.keycloak_authentication_execution.ldap_users_only_link = {
          realm_id = "\${data.keycloak_realm.scottylabs.id}";
          parent_flow_alias = "\${keycloak_authentication_flow.ldap_users_only.alias}";
          authenticator = "idp-auto-link";
          requirement = "REQUIRED";
          priority = 20;
        };

        resource.keycloak_authentication_flow.saml_post_login = {
          realm_id = "\${data.keycloak_realm.scottylabs.id}";
          alias = "SAML post login";
          description = "Uses the \"Remember me\" authenticator for persistent cookies";
        };

        resource.keycloak_authentication_execution.saml_post_login_remember_me = {
          realm_id = "\${data.keycloak_realm.scottylabs.id}";
          parent_flow_alias = "\${keycloak_authentication_flow.saml_post_login.alias}";
          authenticator = "remember-me-authenticator";
          requirement = "REQUIRED";
        };

        resource.keycloak_oidc_identity_provider.cmu = {
          realm = "\${data.keycloak_realm.scottylabs.id}";
          alias = "cmu";
          display_name = "CMU";
          gui_order = "0";
          store_token = true;
          trust_email = true;
          sync_mode = "IMPORT";
          first_broker_login_flow_alias = "\${keycloak_authentication_flow.ldap_users_only.alias}";
          post_broker_login_flow_alias = "\${keycloak_authentication_flow.saml_post_login.alias}";
          backchannel_supported = false;
          validate_signature = true;
          client_id = "9e6c9456-6584-42aa-8d2a-1ba4e45dd0a6";
          client_secret_wo = "\${ephemeral.vault_kv_secret_v2.keycloak_idp.data[\"CMU_CLIENT_SECRET\"]}";
          client_secret_wo_version = 1;
          authorization_url = "${cmuEntra}/oauth2/v2.0/authorize";
          token_url = "${cmuEntra}/oauth2/v2.0/token";
          logout_url = "${cmuEntra}/oauth2/v2.0/logout";
          user_info_url = "https://graph.microsoft.com/oidc/userinfo";
          jwks_url = "${cmuEntra}/discovery/v2.0/keys";
          issuer = "${cmuEntra}/v2.0";
          default_scopes = "openid profile email offline_access";
          extra_config = {
            clientAuthMethod = "client_secret_post";
            pkceEnabled = "true";
            pkceMethod = "S256";
            # auto-link keys on the localpart, so reject non-Andrew usernames
            filteredByClaim = "true";
            claimFilterName = "preferred_username";
            claimFilterValue = "(?i)[^@]+@andrew\\.cmu\\.edu";
          };
        };

        resource.keycloak_saml_identity_provider.cmu_saml = {
          realm = "\${data.keycloak_realm.scottylabs.id}";
          alias = "cmu-saml";
          display_name = "CMU SAML";
          enabled = false;
          store_token = false;
          trust_email = true;
          link_only = true;
          hide_on_login_page = true;
          sync_mode = "FORCE";
          gui_order = "7";
          first_broker_login_flow_alias = "\${keycloak_authentication_flow.ldap_users_only.alias}";
          post_broker_login_flow_alias = "\${keycloak_authentication_flow.saml_post_login.alias}";
          entity_id = "https://idp.scottylabs.org/realms/scottylabs";
          single_sign_on_service_url = "https://login.cmu.edu/idp/profile/SAML2/POST/SSO";
          name_id_policy_format = "Transient";
          principal_type = "FRIENDLY_ATTRIBUTE";
          principal_attribute = "eduPersonPrincipalName";
          validate_signature = true;
          want_authn_requests_signed = true;
          signature_algorithm = "RSA_SHA256";
          xml_sign_key_info_key_name_transformer = "KEY_ID";
          post_binding_authn_request = true;
          post_binding_response = true;
          extra_config = {
            idpEntityId = "https://login.cmu.edu/idp/shibboleth";
            # signing keys from metadata, no pinned cert
            useMetadataDescriptorUrl = "true";
            metadataDescriptorUrl = "https://login.cmu.edu/idp/shibboleth";
            allowCreate = "true";
            attributeConsumingServiceIndex = "0";
          };
        };

        # TODO: discord IdP unavailable without the keycloak-discord server plugin

        resource.keycloak_custom_identity_provider_mapper = {
          slack_id =
            oidcMapper "\${keycloak_oidc_identity_provider.slack.alias}" "slack_id"
              "https://slack\\.com/user_id";
          slack_email = oidcMapper "\${keycloak_oidc_identity_provider.slack.alias}" "slack_email" "email";
          slack_name = oidcMapper "\${keycloak_oidc_identity_provider.slack.alias}" "slack_name" "name";
          google_id = oidcMapper "\${keycloak_oidc_google_identity_provider.google.alias}" "google_id" "sub";
          google_email =
            oidcMapper "\${keycloak_oidc_google_identity_provider.google.alias}" "google_email"
              "email";
          google_name =
            oidcMapper "\${keycloak_oidc_google_identity_provider.google.alias}" "google_name"
              "name";
          apple_id = appleMapper "apple_id" "sub";
          apple_email = appleMapper "apple_email" "email";
          cmudev_id = {
            realm = "\${data.keycloak_realm.scottylabs.id}";
            name = "cmudev_id";
            identity_provider_alias = "\${keycloak_oidc_identity_provider.cmu_git.alias}";
            identity_provider_mapper = "oidc-user-attribute-idp-mapper";
            extra_config = {
              claim = "sub";
              "user.attribute" = "cmudev_id";
              syncMode = "FORCE";
            };
          };
          cmudev_username = {
            realm = "\${data.keycloak_realm.scottylabs.id}";
            name = "cmudev_username";
            identity_provider_alias = "\${keycloak_oidc_identity_provider.cmu_git.alias}";
            identity_provider_mapper = "oidc-user-attribute-idp-mapper";
            extra_config = {
              claim = "preferred_username";
              "user.attribute" = "cmudev_username";
              syncMode = "FORCE";
            };
          };
          cmudev_email = {
            realm = "\${data.keycloak_realm.scottylabs.id}";
            name = "cmudev_email";
            identity_provider_alias = "\${keycloak_oidc_identity_provider.cmu_git.alias}";
            identity_provider_mapper = "oidc-user-attribute-idp-mapper";
            extra_config = {
              claim = "email";
              "user.attribute" = "cmudev_email";
              syncMode = "FORCE";
            };
          };
          cmudev_name = {
            realm = "\${data.keycloak_realm.scottylabs.id}";
            name = "cmudev_name";
            identity_provider_alias = "\${keycloak_oidc_identity_provider.cmu_git.alias}";
            identity_provider_mapper = "oidc-user-attribute-idp-mapper";
            extra_config = {
              claim = "name";
              "user.attribute" = "cmudev_name";
              syncMode = "FORCE";
            };
          };
          cmu_username = {
            realm = "\${data.keycloak_realm.scottylabs.id}";
            name = "username";
            identity_provider_alias = "\${keycloak_oidc_identity_provider.cmu.alias}";
            identity_provider_mapper = "oidc-username-idp-mapper";
            extra_config = {
              # andrewid@andrew.cmu.edu -> andrewid, matching LDAP
              template = "$\${CLAIM.preferred_username | localpart}";
              target = "BROKER_USERNAME";
              syncMode = "INHERIT";
            };
          };
          cmu_saml_username = {
            realm = "\${data.keycloak_realm.scottylabs.id}";
            name = "username";
            identity_provider_alias = "\${keycloak_saml_identity_provider.cmu_saml.alias}";
            identity_provider_mapper = "saml-username-idp-mapper";
            extra_config = {
              template = "$\${ATTRIBUTE.urn:oid:1.3.6.1.4.1.5923.1.1.1.6 | localpart}";
              target = "BROKER_USERNAME";
              syncMode = "INHERIT";
            };
          };
        };
      }
    ];
  };
}
