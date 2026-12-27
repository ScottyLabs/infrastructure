{ config, data, ... }:
let
  inherit (config.dns) hosts zones;
  inherit (config.flake.dns.org.scottylabs) atlantis secrets;
in
{
  flake.modules.terranix.base =
    { lib, config, ... }:
    {
      options.dns = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              zone = lib.mkOption {
                type = lib.types.str;
                default = "scottylabs.org";
              };
              name = lib.mkOption {
                type = lib.types.str;
                description = "Record name relative to the zone, such as @ for the apex.";
              };
              target = lib.mkOption {
                type = lib.types.str;
                description = "Record content, such as an A address or TXT value.";
              };
              type = lib.mkOption {
                type = lib.types.str;
                default = "CNAME";
              };
              priority = lib.mkOption {
                type = lib.types.nullOr lib.types.int;
                default = null;
                description = "MX priority.";
              };
              proxied = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
              comment = lib.mkOption { type = lib.types.str; };
            };
          }
        );
        default = { };
        description = "DNS records to provision (identifier -> entry).";
      };

      options.cloudflare.tokens = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              accountPermissions = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Account-scoped permission group names, such as Email Sending Write.";
              };
              zonePermissions = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Zone-scoped permission group names, such as DNS Write.";
              };
              zones = lib.mkOption {
                type = lib.types.nullOr (lib.types.listOf lib.types.str);
                default = null;
                description = "Zones the zone permissions apply to, or null for every zone in the account.";
              };
              bucketPermissions = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "R2 bucket-scoped permission group names, such as Workers R2 Storage Bucket Item Write.";
              };
              buckets = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "R2 buckets the bucket permissions apply to.";
              };
              hosts = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ atlantis.HOST ];
                description = "Hosts whose IP addresses can use the token";
              };
            };
          }
        );
        default = { };
        description = "Cloudflare API tokens to provision and store in OpenBao (name -> permissions).";
      };

      options.cloudflare.token = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = if config.dns != { } then "terranix-dns" else null;
        defaultText = lib.literalExpression ''if config.dns != { } then "terranix-dns" else null'';
        description = "Provisioned Cloudflare token this configuration uses, such as terranix-hosts.";
      };

      config = {
        assertions =
          map
            (block: {
              assertion = config.${block} == { };
              message = "OpenTofu ${block} blocks are not allowed. Carry out stage changes imperatively on infra-01 instead.";
            })
            [
              "import"
              "moved"
              "removed"
            ];

        terraform.required_providers = {
          cloudflare = lib.mkIf (config.cloudflare.token != null || config.cloudflare.tokens != { }) {
            source = "cloudflare/cloudflare";
            version = "~> 5.0";
          };
          vault = {
            source = "hashicorp/vault";
            version = "~> 5.0";
          };
        };

        credentials.cloudflare_token = lib.mkIf (config.cloudflare.token != null) {
          path = "infra/cloudflare-${config.cloudflare.token}";
          readOnly = true;
        };

        provider = {
          cloudflare = lib.mkIf (config.cloudflare.token != null) {
            api_token = "\${ephemeral.vault_kv_secret_v2.cloudflare_token.data[\"TOKEN\"]}";
          };
          vault = {
            address = "http://${secrets.PROXY.address}";
            skip_child_token = true;
          };
        };

        data.cloudflare_api_token_permission_groups_list = lib.mkIf (config.cloudflare.tokens != { }) {
          all = { };
        };

        resource.cloudflare_dns_record.this = lib.mkIf (config.dns != { }) {
          for_each = lib.mapAttrs (_: e: {
            inherit (e)
              name
              type
              comment
              priority
              proxied
              ;
            zone_id = zones.${e.zone};
            content = e.target;
          }) config.dns;
          zone_id = "\${each.value.zone_id}";
          name = "\${each.value.name}";
          content = "\${each.value.content}";
          type = "\${each.value.type}";
          # Terranix omits null priorities
          priority = "\${try(each.value.priority, null)}";
          ttl = 1;
          proxied = "\${each.value.proxied}";
          comment = "\${each.value.comment} - managed by terranix";
        };

        locals = lib.mkIf (config.cloudflare.tokens != { }) {
          cloudflare_permission_groups = "\${{ for g in data.cloudflare_api_token_permission_groups_list.all.result : g.name => g.id... }}";
        };

        resource.cloudflare_api_token = lib.mkIf (config.cloudflare.tokens != { }) (
          lib.mapAttrs (
            name: token:
            let
              permissionGroups = map (group: {
                id = "\${one(local.cloudflare_permission_groups[\"${group}\"])}";
              });
              zoneResources =
                if token.zones == null then
                  {
                    "com.cloudflare.api.account.${data.cloudflareAccount}"."com.cloudflare.api.account.zone.*" = "*";
                  }
                else
                  lib.listToAttrs (
                    map (zone: lib.nameValuePair "com.cloudflare.api.account.zone.${zones.${zone}}" "*") token.zones
                  );
            in
            {
              inherit name;
              policies =
                lib.optional (token.accountPermissions != [ ]) {
                  effect = "allow";
                  permission_groups = permissionGroups token.accountPermissions;
                  resources = builtins.toJSON { "com.cloudflare.api.account.${data.cloudflareAccount}" = "*"; };
                }
                ++ lib.optional (token.zonePermissions != [ ]) {
                  effect = "allow";
                  permission_groups = permissionGroups token.zonePermissions;
                  resources = builtins.toJSON zoneResources;
                }
                ++ lib.optional (token.bucketPermissions != [ ]) {
                  effect = "allow";
                  permission_groups = permissionGroups token.bucketPermissions;
                  resources = builtins.toJSON (
                    lib.genAttrs (map (
                      bucket: "com.cloudflare.edge.r2.bucket.${data.cloudflareAccount}_default_${bucket}"
                    ) token.buckets) (_: "*")
                  );
                };
              condition.request_ip."in" = map (host: "${hosts.${host}.A}/32") token.hosts;
            }
          ) config.cloudflare.tokens
        );

        resource.vault_kv_secret_v2 = lib.mkIf (config.cloudflare.tokens != { }) (
          lib.mapAttrs' (
            name: token:
            lib.nameValuePair "cloudflare_${name}" {
              mount = "secret";
              name = "infra/cloudflare-${name}";
              # R2's S3 credentials are the token ID and the SHA-256 of its value
              data_json =
                if token.bucketPermissions != [ ] then
                  "\${jsonencode({ TOKEN = cloudflare_api_token.${name}.value, ACCESS_KEY_ID = cloudflare_api_token.${name}.id, SECRET_ACCESS_KEY = sha256(cloudflare_api_token.${name}.value) })}"
                else
                  "\${jsonencode({ TOKEN = cloudflare_api_token.${name}.value })}";
            }
          ) config.cloudflare.tokens
        );
      };
    };

  perSystem =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      projects = lib.removeAttrs config.terranix.terranixConfigurations [ "garage" ];
    in
    {
      terranix.exportDevShells = false;

      # Hash the same config that Terranix serializes to config.tf.json
      packages.atlantis-config-hashes = pkgs.writeText "atlantis-config-hashes.json" (
        builtins.toJSON (
          lib.mapAttrs (
            _: project:
            builtins.hashString "sha256" (builtins.toJSON project.result.terraformConfiguration.config)
          ) projects
        )
      );

      packages.atlantis-yaml = pkgs.writeText "atlantis.yaml" (
        builtins.toJSON {
          version = 3;
          parallel_plan = true;
          parallel_apply = true;
          projects = lib.mapAttrsToList (name: _: {
            inherit name;
            dir = ".";
            workspace = name;
            autoplan.when_modified = [ "**/*" ];
            execution_order_group = if name == "cloudflare-tokens" then 0 else 1;
          }) projects;
        }
      );

      # Exchanges Atlantis's Vault token for an OpenBao identity token that Google trusts
      packages.openbao-google-token = pkgs.writeShellApplication {
        name = "openbao-google-token";
        runtimeInputs = [
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          role=$1
          vault=http://${secrets.PROXY.address}/v1
          child=$(curl -sf -X POST -H "X-Vault-Token: $VAULT_TOKEN" -d '{"entity_alias":"atlantis"}' "$vault/auth/token/create/atlantis" | jq -r .auth.client_token)
          curl -sf -H "X-Vault-Token: $child" "$vault/identity/oidc/token/$role" \
            | jq -c '{version: 1, success: true, token_type: "urn:ietf:params:oauth:token-type:jwt", id_token: .data.token, expiration_time: (now + .data.ttl | floor)}'
        '';
      };
    };
}
