let
  terrier = "\${keycloak_realm.terrier.id}";
  realmUrl = "https://idp.scottylabs.org/realms/terrier";
  symbolon = "https://auth.terrier.build";

  universityAttributes = [
    {
      attr = "email";
      saml = "urn:oid:0.9.2342.19200300.100.1.3";
    }
    {
      attr = "firstName";
      saml = "urn:oid:2.5.4.42";
    }
    {
      attr = "lastName";
      saml = "urn:oid:2.5.4.4";
    }
    {
      attr = "eduPersonPrincipalName";
      saml = "urn:oid:1.3.6.1.4.1.5923.1.1.1.6";
      claim = "eduperson_principal_name";
    }
    {
      attr = "subjectId";
      saml = "urn:oasis:names:tc:SAML:attribute:subject-id";
    }
    {
      attr = "eduPersonScopedAffiliation";
      saml = "urn:oid:1.3.6.1.4.1.5923.1.1.1.9";
      claim = "eduperson_scoped_affiliation";
      multi = true;
    }
    {
      attr = "school";
      saml = "urn:oid:2.5.4.10";
      claim = "school";
    }
  ];

  claimAttributes = builtins.filter (a: a ? claim) universityAttributes;

  relay = "https://oauth.scottylabs.org/oauth2/callback";
  devRelay = "http://localhost:8090/oauth2/callback";

  clients = {
    terrier = relay;
    terrier-staging = relay;
    terrier-dev = devRelay;
  };

  # Preview shares the staging client
  profiles = {
    prod = "terrier";
    staging = "terrier-staging";
    preview = "terrier-staging";
    dev = "terrier-dev";
  };

  clientKey = builtins.replaceStrings [ "-" ] [ "_" ];

  profileSecrets =
    clientId:
    let
      client = "keycloak_openid_client.${clientKey clientId}";
    in
    {
      OIDC_CLIENT_ID = "${client}.client_id";
      OIDC_CLIENT_SECRET = "${client}.client_secret";
      KEYCLOAK_URL = ''"https://idp.scottylabs.org"'';
      KEYCLOAK_REALM = "keycloak_realm.terrier.realm";
      OAUTH_RELAY_URL = ''"${clients.${clientId}}"'';
    };

  federatedAttr =
    name: display: extra:
    {
      inherit name;
      display_name = display;
      permissions = [
        {
          view = [
            "admin"
            "user"
          ];
          edit = [ "admin" ];
        }
      ];
    }
    // extra;

  # Asked for on first login when missing
  nameAttr = name: display: {
    inherit name;
    display_name = display;
    required_for_roles = [ "user" ];
    permissions = [
      {
        view = [
          "admin"
          "user"
        ];
        edit = [
          "admin"
          "user"
        ];
      }
    ];
    validator = [
      {
        name = "length";
        config.max = "255";
      }
      { name = "person-name-prohibited-characters"; }
    ];
  };
in
{
  perSystem = _: {
    terranix.terranixConfigurations.keycloak.modules = [
      {
        resource.keycloak_realm.terrier = {
          realm = "terrier";
          display_name = "Terrier";
          login_theme = "brokered";
          registration_allowed = false;
          reset_password_allowed = false;
          remember_me = true;
          default_signature_algorithm = "RS256";

          sso_session_idle_timeout = "24h";
          sso_session_max_lifespan = "168h";
          offline_session_idle_timeout = "720h";
          offline_session_max_lifespan = "1440h";
          offline_session_max_lifespan_enabled = false;
          access_token_lifespan = "5m";

          smtp_server = {
            host = "smtp.mx.cloudflare.net";
            port = "465";
            ssl = true;
            starttls = false;
            from = "noreply@scottylabs.org";
            from_display_name = "Terrier";
            auth = {
              username = "api_token";
              # Resolved by Keycloak's file vault from the terrier_smtp credential
              password = "$\${vault.smtp}";
            };
          };
        };

        resource.keycloak_required_action.terrier_update_password = {
          realm_id = terrier;
          alias = "UPDATE_PASSWORD";
          enabled = false;
        };

        resource.keycloak_saml_identity_provider.terrier_university = {
          realm = terrier;
          alias = "university";
          display_name = "University";
          gui_order = "0";
          # symbolon only forwards mail from the IdP's own domains
          trust_email = true;
          store_token = false;
          sync_mode = "FORCE";
          entity_id = realmUrl;
          single_sign_on_service_url = "${symbolon}/saml/sso";
          backchannel_supported = false;
          # symbolon puts the ePPN, or subject-id without one, in the NameID
          name_id_policy_format = "Persistent";
          principal_type = "SUBJECT";
          validate_signature = true;
          want_assertions_signed = true;
          want_authn_requests_signed = false;
          post_binding_response = true;
          extra_config = {
            idpEntityId = "${symbolon}/saml/idp";
            # signing keys from metadata, no pinned cert
            useMetadataDescriptorUrl = "true";
            metadataDescriptorUrl = "${symbolon}/saml/metadata";
            allowCreate = "true";
          };
        };

        data.vault_kv_secret_v2.keycloak_terrier_google = {
          mount = "secret";
          name = "infra/keycloak-terrier-google";
        };

        resource.keycloak_oidc_google_identity_provider.terrier_google = {
          realm = terrier;
          gui_order = "1";
          trust_email = true;
          store_token = false;
          sync_mode = "FORCE";
          default_scopes = "openid profile email";
          client_id = "\${data.vault_kv_secret_v2.keycloak_terrier_google.data[\"CLIENT_ID\"]}";
          client_secret = "\${data.vault_kv_secret_v2.keycloak_terrier_google.data[\"CLIENT_SECRET\"]}";
        };

        resource.keycloak_custom_identity_provider_mapper = builtins.listToAttrs (
          map (a: {
            name = "terrier_university_${a.attr}";
            value = {
              realm = terrier;
              name = a.attr;
              identity_provider_alias = "\${keycloak_saml_identity_provider.terrier_university.alias}";
              identity_provider_mapper = "saml-user-attribute-idp-mapper";
              extra_config = {
                "attribute.name" = a.saml;
                "user.attribute" = a.attr;
                syncMode = "INHERIT";
              };
            };
          }) universityAttributes
        );

        resource.keycloak_realm_user_profile.terrier = {
          realm_id = terrier;
          attribute = [
            (federatedAttr "username" "\$\${username}" {
              validator = [
                {
                  name = "length";
                  config = {
                    min = "3";
                    max = "255";
                  };
                }
                { name = "username-prohibited-characters"; }
                { name = "up-username-not-idn-homograph"; }
              ];
            })
            (federatedAttr "email" "\$\${email}" {
              validator = [
                { name = "email"; }
                {
                  name = "length";
                  config.max = "255";
                }
              ];
            })
            (nameAttr "firstName" "\$\${firstName}")
            (nameAttr "lastName" "\$\${lastName}")
            (federatedAttr "eduPersonPrincipalName" "Principal Name" { })
            (federatedAttr "subjectId" "Subject ID" { })
            (federatedAttr "eduPersonScopedAffiliation" "Affiliations" { multi_valued = true; })
            (federatedAttr "school" "School" { })
          ];
        };

        resource.keycloak_openid_client_scope.terrier_university = {
          realm_id = terrier;
          name = "university";
          description = "Identity and affiliation from university login";
          include_in_token_scope = true;
        };

        resource.keycloak_openid_user_attribute_protocol_mapper = builtins.listToAttrs (
          map (a: {
            name = "terrier_university_${a.claim}";
            value = {
              realm_id = terrier;
              client_scope_id = "\${keycloak_openid_client_scope.terrier_university.id}";
              name = a.claim;
              user_attribute = a.attr;
              claim_name = a.claim;
              multivalued = a.multi or false;
            };
          }) claimAttributes
        );

        resource.keycloak_realm_default_client_scopes.terrier = {
          realm_id = terrier;
          default_scopes = [
            "acr"
            "basic"
            "email"
            "profile"
            "roles"
            "web-origins"
            "\${keycloak_openid_client_scope.terrier_university.name}"
          ];
        };

        resource.keycloak_openid_client = builtins.listToAttrs (
          builtins.attrValues (
            builtins.mapAttrs (clientId: redirect: {
              name = clientKey clientId;
              value = {
                realm_id = terrier;
                client_id = clientId;
                name = clientId;
                access_type = "CONFIDENTIAL";
                standard_flow_enabled = true;
                direct_access_grants_enabled = false;
                pkce_code_challenge_method = "S256";
                valid_redirect_uris = [ redirect ];
                web_origins = [ "+" ];
              };
            }) clients
          )
        );

        resource.vault_kv_secret_v2 = builtins.listToAttrs (
          builtins.concatLists (
            builtins.attrValues (
              builtins.mapAttrs (
                profile: clientId:
                builtins.attrValues (
                  builtins.mapAttrs (var: value: {
                    name = "terrier_${profile}_${var}";
                    value = {
                      mount = "secret";
                      name = "secretspec/terrier/${profile}/${var}";
                      data_json = "\${jsonencode({ value = ${value} })}";
                    };
                  }) (profileSecrets clientId)
                )
              ) profiles
            )
          )
        );
      }
    ];
  };
}
