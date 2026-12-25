{ data, ... }:
{
  # OIDC login for caddy vhosts
  flake.modules.nixos.caddy-sso =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.scottylabs.caddy.sso;

      realm = "scottylabs";
      group = "/projects/devops";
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
            realm ${site.realm}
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
        '') cfg.sites
      );
    in
    {
      options.scottylabs.caddy.sso.sites = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              options = {
                domain = lib.mkOption {
                  type = lib.types.str;
                  description = "Caddy virtual host gated behind OIDC login";
                };

                publicPaths = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Caddy path patterns served without login";
                };

                protectedPaths = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Caddy path patterns to limit login to";
                };

                realm = lib.mkOption {
                  type = lib.types.str;
                  default = realm;
                  description = "caddy-security realm";
                };

                metadataUrl = lib.mkOption {
                  type = lib.types.str;
                  default = "http://127.0.0.1:${toString data.ports.keycloak.http}/realms/${realm}/.well-known/openid-configuration";
                  description = "OIDC discovery URL";
                };

                clientId = lib.mkOption {
                  type = lib.types.str;
                  default = name;
                  defaultText = lib.literalExpression "name";
                  description = "OIDC client ID";
                };

                group = lib.mkOption {
                  type = lib.types.str;
                  default = group;
                  description = "Group required to log in";
                };

                secretFiles = lib.mkOption {
                  type = lib.types.nullOr (
                    lib.types.submodule {
                      options = {
                        oidc = lib.mkOption {
                          type = lib.types.path;
                          description = "File holding the client secret";
                        };
                        jwt = lib.mkOption {
                          type = lib.types.path;
                          description = "File holding the session key";
                        };
                      };
                    }
                  );
                  default = null;
                  description = ''
                    Files holding the client secret and session key.
                    When null, they come from OpenBao at infra/<name>-oidc and infra/<name>-jwt.
                  '';
                };
              };
            }
          )
        );
        default = { };
        description = "Virtual hosts gated behind OIDC login";
      };

      config = lib.mkIf (cfg.sites != { }) {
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

                redir /auth/login https://${site.domain}/auth/oauth2/${site.realm}/ 302

                route /auth* {
                  authenticate with ${name}-portal
                }
              '';
            }
          ) cfg.sites;
        };

        systemd.services.caddy = {
          vault.infraSecrets = lib.concatMapAttrs (
            name: site:
            lib.optionalAttrs (site.secretFiles == null) {
              "${name}-oidc" = {
                path = "${name}-oidc";
                key = "CLIENT_SECRET";
              };
              "${name}-jwt" = {
                path = "${name}-jwt";
                key = "SECRET";
              };
            }
          ) cfg.sites;

          serviceConfig = {
            LoadCredential = lib.concatLists (
              lib.mapAttrsToList (
                name: site:
                lib.optionals (site.secretFiles != null) [
                  "${name}-oidc:${site.secretFiles.oidc}"
                  "${name}-jwt:${site.secretFiles.jwt}"
                ]
              ) cfg.sites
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
                  '') cfg.sites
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
