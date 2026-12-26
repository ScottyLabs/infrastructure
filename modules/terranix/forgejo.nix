{ config, ... }:
let
  inherit (config.flake.dns.dev.cmu) git;
  inherit (config.flake.modules) terranix;
in
{
  flake.modules.terranix.forgejo =
    { config, lib, ... }:
    let
      inherit (config.forgejo) bots;
    in
    {
      imports = [ terranix.random ];

      options.forgejo.bots = lib.mkOption {
        type = lib.types.attrsOf (lib.types.listOf lib.types.str);
        default = { };
        description = "Token scopes of each Forgejo bot account";
      };

      config = {
        terraform.required_providers.forgejo = {
          source = "svalabs/forgejo";
          version = "~> 1.0";
        };

        variable.forgejo_url = {
          type = "string";
          default = "https://${git.FQDN}";
        };
        credentials.forgejo = {
          path = "tofu/forgejo";
          readOnly = true;
        };

        provider.forgejo = [
          {
            host = "\${var.forgejo_url}";
            api_token = "\${ephemeral.vault_kv_secret_v2.forgejo.data[\"TOKEN\"]}";
          }
        ]
        # Forgejo creates tokens only over basic auth
        ++ map (name: {
          alias = name;
          host = "\${var.forgejo_url}";
          username = "\${forgejo_user.${name}.login}";
          password = "\${random_password.${name}_forgejo.result}";
        }) (lib.attrNames bots);

        resource = {
          random_password = lib.mapAttrs' (
            name: _:
            lib.nameValuePair "${name}_forgejo" {
              length = 64;
              special = false;
            }
          ) bots;

          forgejo_user = lib.mapAttrs (name: _: {
            login = name;
            full_name = name;
            email = "ops+${name}@scottylabs.org";
            password = "\${random_password.${name}_forgejo.result}";
            must_change_password = false;
          }) bots;

          forgejo_personal_access_token = lib.mapAttrs (name: scopes: {
            inherit name scopes;
            provider = "forgejo.${name}";
            user = "\${forgejo_user.${name}.login}";
          }) bots;

          vault_kv_secret_v2 = lib.mapAttrs' (
            name: _:
            lib.nameValuePair "${name}_forgejo" {
              mount = "secret";
              name = "infra/${name}-forgejo";
              data_json = "\${jsonencode({ TOKEN = forgejo_personal_access_token.${name}.token })}";
            }
          ) bots;
        };
      };
    };
}
