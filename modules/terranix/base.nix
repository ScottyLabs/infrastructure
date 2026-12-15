{
  data,
  inputs,
  lib,
  ...
}:
let
  # Per-host tunnel IDs from scottylabs.cloudflared.tunnelId
  tunnelIds = lib.filterAttrs (_: id: id != null) (
    lib.mapAttrs (
      _: host: host.config.scottylabs.cloudflared.tunnelId or null
    ) inputs.self.nixosConfigurations
  );

  tunnelIdFor =
    record: host:
    tunnelIds.${host} or (throw "dns.${record}: host ${host} has no scottylabs.cloudflared.tunnelId");

  hostAddress =
    token: host:
    "${
      inputs.self.nixosConfigurations.${host}.config.scottylabs.ipAddress
        or (throw "cloudflare.tokens.${token}: host ${host} has no scottylabs.ipAddress")
    }/32";

  atlantisHosts = lib.attrNames (
    lib.filterAttrs (
      _: host: host.config.services.atlantis.enable or false
    ) inputs.self.nixosConfigurations
  );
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
              host = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Serving host, such as scottylabs-infra-01; renders a CNAME to its FQDN.";
              };
              tunnel = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Host whose Cloudflare Tunnel serves this record.";
              };
              target = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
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
                default = atlantisHosts;
                description = "Hosts whose IP addresses can use the token, defaulting to the hosts that run Atlantis.";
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
        terraform.required_providers = {
          cloudflare = lib.mkIf (config.cloudflare.token != null || config.cloudflare.tokens != { }) {
            source = "cloudflare/cloudflare";
            version = "~> 5.0";
          };
          keycloak = {
            source = "keycloak/keycloak";
            version = "~> 5.10";
          };
          vault = {
            source = "hashicorp/vault";
            version = "~> 5.0";
          };
          garage = {
            source = "registry.terraform.io/jkossis/garage";
            version = "~> 1.0";
          };
          random = {
            source = "hashicorp/random";
            version = "~> 3.0";
          };
        };

        variable.garage_admin_token.sensitive = true;

        ephemeral.vault_kv_secret_v2 = {
          cloudflare_token = lib.mkIf (config.cloudflare.token != null) {
            mount = "secret";
            name = "infra/cloudflare-${config.cloudflare.token}";
          };
          keycloak = {
            mount = "secret";
            name = "infra/keycloak-terranix";
          };
        };

        provider = {
          cloudflare = lib.mkIf (config.cloudflare.token != null) {
            api_token = "\${ephemeral.vault_kv_secret_v2.cloudflare_token.data[\"TOKEN\"]}";
          };
          keycloak = {
            client_id = "\${ephemeral.vault_kv_secret_v2.keycloak.data[\"CLIENT_ID\"]}";
            client_secret = "\${ephemeral.vault_kv_secret_v2.keycloak.data[\"CLIENT_SECRET\"]}";
            url = "https://idp.scottylabs.org";
          };
          vault.address = "http://127.0.0.1:8200";
          garage = {
            endpoint = "http://127.0.0.1:3903";
            token = "\${var.garage_admin_token}";
          };
        };

        data = {
          keycloak_realm.scottylabs.realm = "scottylabs";
          cloudflare_api_token_permission_groups_list = lib.mkIf (config.cloudflare.tokens != { }) {
            all = { };
          };
        };

        resource.cloudflare_dns_record.this = lib.mkIf (config.dns != { }) {
          for_each = lib.mapAttrs (
            name: e:
            assert lib.assertMsg (
              lib.count (v: v != null) [
                e.host
                e.target
                e.tunnel
              ] == 1
            ) "dns.${name}: exactly one of host, target, or tunnel must be set";
            {
              inherit (e)
                name
                type
                comment
                priority
                ;
              zone_id = data.zones.${e.zone} or (throw "dns.${name}: zone ${e.zone} is not in zones.nix");
              # Tunnel CNAMEs only resolve through the Cloudflare proxy
              proxied = e.proxied || e.tunnel != null;
              content =
                if e.host != null then
                  let
                    inherit (inputs.self.nixosConfigurations.${e.host}.config) networking scottylabs;
                  in
                  "${networking.hostName}.${scottylabs.domain}"
                else if e.tunnel != null then
                  "${tunnelIdFor name e.tunnel}.cfargotunnel.com"
                else
                  e.target;
            }
          ) config.dns;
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
                    map (
                      zone:
                      lib.nameValuePair "com.cloudflare.api.account.zone.${data.zones.${zone} or (throw "cloudflare.tokens.${name}: zone ${zone} is not in zones.nix")}" "*"
                    ) token.zones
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
              condition.request_ip."in" = map (hostAddress name) token.hosts;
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
    {
      terranix.exportDevShells = false;

      packages.atlantis-yaml = pkgs.writeText "atlantis.yaml" (
        builtins.toJSON {
          version = 3;
          parallel_plan = true;
          parallel_apply = true;
          projects = lib.mapAttrsToList (name: _: {
            inherit name;
            dir = ".";
            workspace = name;
            autoplan.when_modified = [ "modules/**" ];
            execution_order_group = if name == "cloudflare-tokens" then 0 else 1;
          }) (lib.removeAttrs config.terranix.terranixConfigurations [ "garage" ]);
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
          vault=http://127.0.0.1:8200/v1
          child=$(curl -sf -X POST -H "X-Vault-Token: $VAULT_TOKEN" -d '{"entity_alias":"atlantis"}' "$vault/auth/token/create/atlantis" | jq -r .auth.client_token)
          curl -sf -H "X-Vault-Token: $child" "$vault/identity/oidc/token/$role" \
            | jq -c '{version: 1, success: true, token_type: "urn:ietf:params:oauth:token-type:jwt", id_token: .data.token, expiration_time: (now + .data.ttl | floor)}'
        '';
      };
    };

  flake.modules.nixos.scottylabs-infra-01-tofu-providers = {
    age.secrets.tofu-providers = {
      file = ../../secrets/scottylabs/infra-01/tofu-providers.age;
      mode = "0400";
    };
  };
}
