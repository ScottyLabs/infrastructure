{ config, lib, ... }:
let
  # Per-project secrets written by the tfgen outputs
  projectSecrets = [
    "SENTRY_DSN"
    "PUBLIC_POSTHOG_KEY"
    "PUBLIC_POSTHOG_HOST"
    "POSTHOG_PROJECT_ID"
    "OIDC_CLIENT_ID"
    "OIDC_CLIENT_SECRET"
    "KEYCLOAK_URL"
    "KEYCLOAK_REALM"
    "OAUTH_RELAY_URL"
    "PROJECT_GROUP"
    "PROJECT_ADMIN_GROUP"
    "KEYCLOAK_ADMIN_CLIENT_ID"
    "KEYCLOAK_ADMIN_CLIENT_SECRET"
    "LITELLM_API_KEY"
    "LITELLM_BASE_URL"
    "CDN_S3_ENDPOINT"
    "CDN_S3_BUCKET"
    "CDN_ACCESS_KEY_ID"
    "CDN_SECRET_ACCESS_KEY"
    "CDN_PUBLIC_URL"
    "EMAIL_FROM"
    "EMAIL_INBOX"
    "SMTP_HOST"
    "SMTP_PORT"
    "SMTP_USERNAME"
    "SMTP_PASSWORD"
  ];
in
{
  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.governance = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/governance.tfstate";
            # Policy for governance CI to manage project identity resources
            resource.vault_policy.governance = {
              name = "governance";
              policy = ''
                # Manage vault policies (project dev/prod policies)
                path "sys/policies/acl/*" {
                  capabilities = ["create", "read", "update", "delete", "list"]
                }

                # Manage identity groups and aliases
                path "identity/group" {
                  capabilities = ["create", "update"]
                }

                path "identity/group/*" {
                  capabilities = ["create", "read", "update", "delete", "list"]
                }

                path "identity/group-alias" {
                  capabilities = ["create", "update"]
                }

                path "identity/group-alias/*" {
                  capabilities = ["create", "read", "update", "delete", "list"]
                }

                # Manage CI identity entities and aliases
                path "identity/entity" {
                  capabilities = ["create", "update"]
                }

                path "identity/entity/*" {
                  capabilities = ["create", "read", "update", "delete", "list"]
                }

                path "identity/entity-alias" {
                  capabilities = ["create", "update"]
                }

                path "identity/entity-alias/*" {
                  capabilities = ["create", "read", "update", "delete", "list"]
                }

                path "identity/lookup/entity" {
                  capabilities = ["update"]
                }

                # Read auth backend config (for mount accessor lookup)
                path "sys/auth" {
                  capabilities = ["read"]
                }

                path "sys/mounts/auth/*" {
                  capabilities = ["read"]
                }

                # Allow vault provider to create child tokens
                path "auth/token/create" {
                  capabilities = ["create", "update"]
                }
              ''
              + lib.concatMapStrings (secret: ''
                path "secret/data/secretspec/+/+/${secret}" {
                  capabilities = ["create", "read", "update", "delete"]
                }

                path "secret/metadata/secretspec/+/+/${secret}" {
                  capabilities = ["create", "read", "update", "delete"]
                }
              '') projectSecrets
              + ''
                # LiteLLM master key for governance to call the management API
                path "secret/data/infra/litellm-master-key" {
                  capabilities = ["read"]
                }

                # Cloudflare token for governance's email feature
                path "secret/data/infra/cloudflare-governance-email" {
                  capabilities = ["read"]
                }

                # Grouper password for governance's grouper axis
                path "secret/data/infra/grouper" {
                  capabilities = ["read"]
                }

                # Read shared CI cache credentials (sccache)
                path "secret/data/shared/*" {
                  capabilities = ["read"]
                }
              '';
            };

            resource.vault_approle_auth_backend_role.governance = {
              backend = "approle";
              role_name = "governance";
              token_policies = [ "\${vault_policy.governance.name}" ];
              token_ttl = 3600;
              token_max_ttl = 86400;
              secret_id_ttl = 0;
            };

            output.governance_approle_role_id.value = "\${vault_approle_auth_backend_role.governance.role_id}";

            # Service-account client governance authenticates as to manage OIDC clients
            resource.keycloak_openid_client.governance_cli = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "governance-cli";
              name = "Governance CLI";
              enabled = true;
              access_type = "CONFIDENTIAL";
              service_accounts_enabled = true;
              standard_flow_enabled = true;
              direct_access_grants_enabled = false;
              frontchannel_logout_enabled = true;
              valid_redirect_uris = [ "/*" ];
              web_origins = [ "/*" ];
            };

            data.keycloak_openid_client.realm_management = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "realm-management";
            };

            # Realm-management roles for managing OIDC clients and reading users
            resource.keycloak_openid_client_service_account_role.governance_cli_realm_management = {
              for_each = ''''${toset(["query-clients", "manage-clients", "view-users"])}'';
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              service_account_user_id = "\${keycloak_openid_client.governance_cli.service_account_user_id}";
              client_id = "\${data.keycloak_openid_client.realm_management.id}";
              role = "\${each.value}";
            };

            # Keycloak's resource server for admin permissions
            data.keycloak_openid_client.admin_permissions = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "admin-permissions";
            };

            resource.keycloak_openid_client_client_policy.governance_cli = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              resource_server_id = "\${data.keycloak_openid_client.admin_permissions.id}";
              name = "governance-cli";
              clients = [ "\${keycloak_openid_client.governance_cli.id}" ];
              decision_strategy = "UNANIMOUS";
              logic = "POSITIVE";
            };

            resource.keycloak_users_admin_permissions.governance_cli = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              name = "governance-cli-users";
              scopes = [ "manage-group-membership" ];
              policies = [ "\${keycloak_openid_client_client_policy.governance_cli.id}" ];
            };

            # Governance creates groups and adds and removes their members
            resource.keycloak_group_admin_permissions.governance_cli = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              name = "governance-cli-groups";
              scopes = [
                "manage"
                "manage-membership"
              ];
              policies = [ "\${keycloak_openid_client_client_policy.governance_cli.id}" ];
            };

            # Grant admin API access
            resource.keycloak_openid_client_default_scopes.governance_cli = {
              realm_id = "\${data.keycloak_realm.scottylabs.id}";
              client_id = "\${keycloak_openid_client.governance_cli.id}";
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

            variable.forgejo_token.sensitive = true;

            # CI secrets with tofu owners
            resource.vault_kv_secret_v2.governance_ci_keycloak_client_id = {
              mount = "secret";
              name = "secretspec/governance/ci/KEYCLOAK_CLIENT_ID";
              data_json = "\${jsonencode({ value = keycloak_openid_client.governance_cli.client_id })}";
            };

            resource.vault_kv_secret_v2.governance_ci_keycloak_client_secret = {
              mount = "secret";
              name = "secretspec/governance/ci/KEYCLOAK_CLIENT_SECRET";
              data_json = "\${jsonencode({ value = keycloak_openid_client.governance_cli.client_secret })}";
            };

            resource.vault_kv_secret_v2.governance_ci_bot_token = {
              mount = "secret";
              name = "secretspec/governance/ci/BOT_TOKEN";
              data_json = "\${jsonencode({ value = var.forgejo_token })}";
            };
          }
        ];
      };
    };
}
