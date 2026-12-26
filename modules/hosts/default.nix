{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (config.dns) hosts;

  hostId = types.nullOr (types.enum (lib.attrNames hosts));
in
{
  options.dns.hosts = mkOption {
    type = types.lazyAttrsOf types.raw;
    readOnly = true;
    description = "SYSTEM nodes keyed by ID";
  };

  config.dns.hosts = lib.listToAttrs (
    map (node: lib.nameValuePair node.SYSTEM.id node) (
      lib.filter (node: node.SYSTEM != null) config.dns.nodes
    )
  );

  config.dns.node =
    { config, ... }:
    let
      inherit (config) SYSTEM;
      key =
        kind: description:
        mkOption {
          type = types.path;
          default = ../../data/host-keys + "/${SYSTEM.organization}/${SYSTEM.name}.${kind}.pub";
          inherit description;
        };
    in
    {
      options = {
        SYSTEM = mkOption {
          default = null;
          description = "Machine configured at this name";
          type = types.nullOr (
            types.submodule (system: {
              options = {
                platform = mkOption {
                  type = types.str;
                  description = "Nix platform";
                };
                organization = mkOption {
                  type = types.str;
                  description = "Organization that owns the machine";
                };
                bastion = mkOption {
                  type = hostId;
                  default = null;
                  description = "Jump host for deploys";
                };
                isDarwin = mkOption {
                  type = types.bool;
                  readOnly = true;
                  default = lib.hasSuffix "-darwin" system.config.platform;
                  description = "Whether the machine runs macOS";
                };
                name = mkOption {
                  type = types.str;
                  readOnly = true;
                  default = lib.head (lib.splitString "." config.FQDN);
                  description = "Hostname";
                };
                id = mkOption {
                  type = types.str;
                  readOnly = true;
                  default = "${system.config.organization}-${system.config.name}";
                  description = "Name of the machine's flake outputs";
                };
              };
            })
          );
        };

        HOST = mkOption {
          type = hostId;
          default = if SYSTEM != null then SYSTEM.id else null;
          description = "Host serving this name";
        };

        A = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "IPv4 address";
        };

        SSH = key "mldsa44-ed25519" "SSH host key";
        AGE = key "age" "Age key that decrypts the host's secrets";
      };
    };
}
