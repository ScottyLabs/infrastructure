{
  config,
  lib,
  withSystem,
  ...
}:
let
  inherit (lib) mkOption types;

  # The garage project's state isn't stored in Garage
  projects = lib.attrNames (lib.removeAttrs config.tofu [ "garage" ]);

  allow =
    capabilities:
    lib.concatMapStrings (path: ''
      path "${path}" {
        capabilities = ${builtins.toJSON capabilities}
      }
    '');
  read = allow [
    "read"
    "list"
  ];
  manage = allow [
    "create"
    "read"
    "update"
    "delete"
    "list"
    "sudo"
  ];
in
{
  flake.modules.terranix.base =
    { config, ... }:
    let
      credentials = lib.attrValues config.credentials;
      planPath = credential: credential.path + lib.optionalString credential.readOnly "-read";

      managed =
        config.managedPaths
        ++ lib.concatMap (secret: [
          "secret/data/${secret.name}"
          "secret/metadata/${secret.name}"
        ]) (lib.attrValues (config.resource.vault_kv_secret_v2 or { }));
    in
    {
      options.managedPaths = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "sys/policies/acl/kennel" ];
        description = "OpenBao paths that the project manages";
      };

      options.credentials = mkOption {
        type = types.attrsOf (
          types.submodule {
            options = {
              path = mkOption {
                type = types.str;
                description = "Path of the secret in OpenBao";
              };
              readOnly = mkOption {
                type = types.bool;
                default = false;
                description = "Whether plans read the secret at <path>-read instead";
              };
            };
          }
        );
        default = { };
        description = "OpenBao secrets that the project reads";
      };

      config = {
        ephemeral.vault_kv_secret_v2 = lib.mapAttrs (_: credential: {
          mount = "secret";
          name =
            if credential.readOnly then
              "\${tofu.applying ? \"${credential.path}\" : \"${planPath credential}\"}"
            else
              credential.path;
        }) config.credentials;

        _meta.policies = {
          plan =
            read (map (credential: "secret/data/${planPath credential}") credentials ++ managed)
            # Used by openbao-google-token
            + lib.optionalString (config.provider ? google) (
              allow [ "update" ] [ "auth/token/create/atlantis" ]
            );

          apply = read (map (credential: "secret/data/${credential.path}") credentials) + manage managed;
        };
      };
    };

  tofu.garage.resource = {
    garage_bucket.project_state = {
      for_each = lib.genAttrs projects (name: name);
      global_alias = "tofu-\${each.key}";
    };

    garage_key.project_state = {
      for_each = lib.genAttrs (projects ++ map (name: "${name}-read") projects) (name: name);
      name = "tofu-\${each.key}";
    };

    garage_bucket_permission.project_state = {
      for_each = lib.concatMapAttrs (name: _: {
        ${name} = {
          project = name;
          write = true;
        };
        "${name}-read" = {
          project = name;
          write = false;
        };
      }) (lib.genAttrs projects (name: name));
      access_key_id = "\${garage_key.project_state[each.key].id}";
      bucket_id = "\${garage_bucket.project_state[each.value.project].id}";
      read = true;
      write = "\${each.value.write}";
      owner = false;
    };

    vault_kv_secret_v2.project_state = {
      for_each = "\${garage_key.project_state}";
      mount = "secret";
      name = "tofu/state/\${each.key}";
      data_json = "\${jsonencode({ AWS_ACCESS_KEY_ID = each.value.id, AWS_SECRET_ACCESS_KEY = each.value.secret_access_key })}";
    };
  };

  tofu.openbao.resource.vault_policy.project = {
    for_each =
      lib.concatMapAttrs
        (
          name: project:
          let
            inherit (project.result.terraformConfiguration._meta) policies;
          in
          {
            "${name}-plan" = policies.plan + read [ "secret/data/tofu/state/${name}-read" ];
            # Includes the plan policy
            "${name}-apply" = policies.plan + policies.apply + read [ "secret/data/tofu/state/${name}" ];
          }
        )
        (
          withSystem "x86_64-linux" (
            { config, ... }: lib.getAttrs projects config.terranix.terranixConfigurations
          )
        );
    name = "tofu-\${each.key}";
    policy = "\${each.value}";
  };
}
