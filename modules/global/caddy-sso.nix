{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (config.flake.dns.org.scottylabs) idp;
  inherit (config.flake.modules) terranix;

  realm = "scottylabs";
  nodes = lib.filter (node: node.SSO != null) config.dns.nodes;

  sessionKey =
    { SSO, ... }:
    let
      key = "${lib.replaceStrings [ "-" ] [ "_" ] SSO.id}_jwt";
    in
    {
      imports = [ terranix.random ];

      resource.random_password.${key} = {
        length = 64;
        special = false;
      };

      resource.vault_kv_secret_v2.${key} = {
        mount = "secret";
        name = "infra/${SSO.id}-jwt";
        data_json = "\${jsonencode({ SECRET = random_password.${key}.result })}";
      };
    };
in
{
  dns.node =
    { config, ... }:
    {
      options.SSO = mkOption {
        default = null;
        description = "Login that Caddy requires for this name";
        type = types.nullOr (
          types.submodule {
            options = {
              id = mkOption {
                type = types.str;
                default = lib.head (lib.splitString "." config.FQDN);
                description = "Name of the login and its Keycloak client";
              };
              publicPaths = mkOption {
                type = types.listOf types.str;
                default = [ ];
                description = "Caddy path patterns served without login";
              };
              protectedPaths = mkOption {
                type = types.listOf types.str;
                default = [ ];
                description = "Caddy path patterns to limit login to";
              };
              group = mkOption {
                type = types.str;
                default = "/projects/devops";
                description = "Group required to log in";
              };
              provider = mkOption {
                default = null;
                description = "OIDC provider to use instead of Keycloak";
                type = types.nullOr (
                  types.submodule {
                    options = {
                      metadataUrl = mkOption {
                        type = types.str;
                        description = "OIDC discovery URL";
                      };
                      clientId = mkOption {
                        type = types.str;
                        description = "OIDC client ID";
                      };
                      clientSecret = mkOption {
                        type = types.str;
                        description = "Name in SECRETS of the client secret";
                      };
                      sessionKey = mkOption {
                        type = types.str;
                        description = "Name in SECRETS of the session key";
                      };
                    };
                  }
                );
              };
            };
          }
        );
      };

      config.OIDC = lib.mkIf (config.SSO != null && config.SSO.provider == null) {
        inherit (config.SSO) id;
        redirects = [ "/auth/oauth2/${realm}/authorization-code-callback" ];
      };

      # Redirects to the login page
      config.PROBE = lib.mkIf (config.SSO != null && config.SSO.protectedPaths == [ ]) {
        status = lib.mkDefault 302;
      };
    };

  tofu = lib.mkMerge (
    map (node: { ${node.STATE} = sessionKey node; }) (
      lib.filter (node: node.SSO.provider == null) nodes
    )
  );

  # OIDC login for caddy vhosts
  flake.modules.nixos.global =
    {
      config,
      host,
      lib,
      pkgs,
      ...
    }:
    let
      sites = lib.listToAttrs (
        map (
          { FQDN, SSO, ... }:
          lib.nameValuePair SSO.id (
            {
              metadataUrl = "http://${idp.PROXY.address}/realms/${realm}/.well-known/openid-configuration";
              clientId = SSO.id;
            }
            // lib.optionalAttrs (SSO.provider != null) SSO.provider
            // removeAttrs SSO [ "id" ]
            // {
              domain = FQDN;
            }
          )
        ) (lib.filter (node: node.HOST == host.HOST) nodes)
      );

      keycloakSites = lib.filterAttrs (_: site: site.provider == null) sites;
      externalSites = lib.filterAttrs (_: site: site.provider != null) sites;

      credentials = "/run/credentials/caddy.service";
      envFile = "/run/caddy/sso.env";
      envVar = name: kind: "SSO_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] name)}_${kind}";

      protectedMatcher =
        site:
        if site.protectedPaths != [ ] then
          "path ${lib.concatStringsSep " " site.protectedPaths}"
        else
          "not path /auth* ${lib.concatStringsSep " " site.publicPaths}";

      securityBlock = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: site: ''
          oauth identity provider ${name}-oidc {
            driver generic
            realm ${realm}
            client_id ${site.clientId}
            client_secret {env.${envVar name "OIDC"}}
            scopes openid email profile
            metadata_url ${site.metadataUrl}
            # keycloak may be stopped during caddy reloads
            delay_start 1
            retry_attempts 60
            retry_interval 2
          }

          authentication portal ${name}-portal {
            crypto default token lifetime 3600
            crypto key sign-verify {env.${envVar name "JWT"}}
            enable identity provider ${name}-oidc
            cookie domain ${site.domain}
            trust login redirect uri domain exact ${site.domain} path prefix /

            # keep the session cookie under the browser's 4 KB limit
            transform user {
              match role ${site.group}
              action overwrite role ${site.group}
            }
            transform user {
              no match role ${site.group}
              action overwrite role authp/guest
            }
          }

          authorization policy ${name}-policy {
            set auth url https://${site.domain}/auth/
            allow roles ${site.group}
            crypto key verify {env.${envVar name "JWT"}}
          }
        '') sites
      );
    in
    {
      config = lib.mkIf (sites != { }) {
        services.caddy = {
          globalConfig = ''
            order authenticate before respond
            order authorize before basicauth

            security {
            ${securityBlock}
            }
          '';

          # authorize runs before the site's own handlers
          virtualHosts = lib.mapAttrs' (
            name: site:
            lib.nameValuePair site.domain {
              extraConfig = lib.mkBefore ''
                @${name}-protected ${protectedMatcher site}
                authorize @${name}-protected with ${name}-policy

                redir /auth/login https://${site.domain}/auth/oauth2/${realm}/ 302

                route /auth* {
                  authenticate with ${name}-portal
                }
              '';
            }
          ) sites;
        };

        systemd.services.caddy = {
          vault.infraSecrets = lib.concatMapAttrs (name: _: {
            "${name}-oidc" = {
              path = "${name}-oidc";
              key = "CLIENT_SECRET";
            };
            "${name}-jwt" = {
              path = "${name}-jwt";
              key = "SECRET";
            };
          }) keycloakSites;

          serviceConfig = {
            LoadCredential = lib.concatLists (
              lib.mapAttrsToList (name: site: [
                "${name}-oidc:${config.sops.secrets.${site.clientSecret}.path}"
                "${name}-jwt:${config.sops.secrets.${site.sessionKey}.path}"
              ]) externalSites
            );
            RuntimeDirectory = "caddy";
            RuntimeDirectoryMode = "0750";
            EnvironmentFile = [ "-${envFile}" ];
            ExecStartPre = [
              (pkgs.writeShellScript "compose-caddy-sso-env" ''
                set -eu
                umask 0077
                : > ${envFile}
                ${lib.concatStrings (
                  lib.mapAttrsToList (name: _: ''
                    if [ -s ${credentials}/${name}-oidc ] && [ -s ${credentials}/${name}-jwt ]; then
                      {
                        printf '${envVar name "OIDC"}=%s\n' "$(cat ${credentials}/${name}-oidc)"
                        printf '${envVar name "JWT"}=%s\n' "$(cat ${credentials}/${name}-jwt)"
                      } >> ${envFile}
                    fi
                  '') sites
                )}
              '')
            ];
          };

          after = [ "keycloak.service" ];
          wants = [ "keycloak.service" ];
        };
      };
    };
}
