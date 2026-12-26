{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (config.flake.modules) terranix;

  realm_id = "\${data.keycloak_realm.scottylabs.id}";

  project =
    {
      FQDN,
      OIDC,
      STATE,
      ...
    }:
    let
      key = lib.replaceStrings [ "-" ] [ "_" ] OIDC.id;
    in
    {
      imports = [ terranix.keycloak ];

      resource = {
        keycloak_openid_client.${key} = {
          inherit realm_id;
          inherit (OIDC) name;
          client_id = OIDC.id;
          enabled = true;
          access_type = "CONFIDENTIAL";
          standard_flow_enabled = true;
          direct_access_grants_enabled = false;
          valid_redirect_uris = map (
            uri: if lib.hasPrefix "/" uri then "https://${FQDN}${uri}" else uri
          ) OIDC.redirects;
        };

        keycloak_openid_group_membership_protocol_mapper."${key}_groups" = {
          inherit realm_id;
          client_id = "\${keycloak_openid_client.${key}.id}";
          name = "groups";
          claim_name = "groups";
          full_path = true;
        };
      }
      # The openbao project uses its client secret directly
      // lib.optionalAttrs (STATE != "openbao") {
        vault_kv_secret_v2."${key}_oidc" = {
          mount = "secret";
          name = "infra/${OIDC.id}-oidc";
          data_json = "\${jsonencode({ CLIENT_SECRET = keycloak_openid_client.${key}.client_secret })}";
        };
      };
    };
in
{
  dns.node =
    { config, ... }:
    {
      options.OIDC = mkOption {
        default = null;
        description = "Keycloak client for the service";
        type = types.nullOr (
          types.submodule (oidc: {
            options = {
              id = mkOption {
                type = types.str;
                default = lib.head (lib.splitString "." config.FQDN);
                description = "Client ID";
              };
              name = mkOption {
                type = types.str;
                default = oidc.config.id;
                description = "Display name";
              };
              redirects = mkOption {
                type = types.listOf types.str;
                description = "Allowed redirect paths or URLs";
              };
            };
          })
        );
      };
    };

  tofu = lib.mkMerge (
    map (node: { ${node.STATE} = project node; }) (
      lib.filter (node: node.OIDC != null) config.dns.nodes
    )
  );
}
