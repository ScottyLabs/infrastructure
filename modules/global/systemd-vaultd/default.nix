{
  config,
  inputs,
  lib,
  ...
}:
let
  inherit (config.flake.dns.org.scottylabs) secrets;
in
{
  dns.node =
    { config, ... }:
    {
      SECRETS = lib.mkIf (config.SYSTEM != null && !config.SYSTEM.isDarwin) (
        lib.genAttrs [ "bao-role-id" "bao-secret-id" ] (_: {
          restartUnits = [ "vault-agent-default.service" ];
        })
      );
    };

  flake.modules.nixos.global =
    {
      config,
      lib,
      options,
      ...
    }:

    {
      imports = [
        inputs.systemd-vaultd.nixosModules.vaultAgent
        inputs.systemd-vaultd.nixosModules.systemdVaultd
      ];

      options.systemd.services = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { config, ... }:
            {
              options.vault.infraSecrets = lib.mkOption {
                type = lib.types.attrsOf (
                  lib.types.submodule {
                    options.path = lib.mkOption { type = lib.types.str; };
                    options.key = lib.mkOption { type = lib.types.str; };
                  }
                );
                default = { };
                description = "OpenBao infra secrets exposed as credentials, keyed by credential name";
              };

              config.vault = lib.mkIf (config.vault.infraSecrets != { }) {
                template = lib.concatStringsSep "\n" (
                  (lib.mapAttrsToList (
                    cred: s:
                    ''{{ with secret "secret/data/infra/${s.path}" }}{{ scratch.MapSet "s" "${cred}" .Data.data.${s.key} }}{{ end }}''
                  ) config.vault.infraSecrets)
                  ++ [ ''{{ scratch.Get "s" | explodeMap | toJSON }}'' ]
                );
                secrets = lib.mapAttrs (_: _: { }) config.vault.infraSecrets;
              };
            }
          )
        );
      };

      config = {
        assertions = lib.mapAttrsToList (name: service: {
          assertion =
            service.vault.environmentTemplate == null
            # systemd requests credentials from abstract socket @<16 random hex>/unit/<unit>/<credential>
            # Past 107 bytes this fails with "No such device or address"
            ||
              lib.stringLength "@0123456789abcdef/unit/${name}-envfile.service/${name}.service.EnvironmentFile"
              <= 107;
          message = "systemd.services.${name}: vault.environmentTemplate needs a service name of at most 21 characters";
        }) config.systemd.services;

        # TODO: replace systemd-vaultd
        services.systemd-vaultd.package =
          options.services.systemd-vaultd.package.default.overrideAttrs
            (old: {
              patches = (old.patches or [ ]) ++ [ ./wait-for-missing-keys.patch ];
            });

        services.vault.agents.default.settings = {
          vault.address =
            if config.services.openbao.enable then
              "http://${secrets.PROXY.address}"
            else
              "https://${secrets.FQDN}";
          auto_auth.method = [
            {
              type = "approle";
              config = {
                role_id_file_path = config.sops.secrets.bao-role-id.path;
                secret_id_file_path = config.sops.secrets.bao-secret-id.path;
                remove_secret_id_file_after_reading = false;
              };
            }
          ];
        };
      };
    };
}
