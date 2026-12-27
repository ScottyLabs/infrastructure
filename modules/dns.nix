{ config, lib, ... }:
let
  inherit (lib) mkOption types;

  node = types.submodule [
    # nib: ignore[list-application] two separate modules
    config.dns.node
    (
      { _prefix, ... }:
      {
        freeformType = types.lazyAttrsOf node;

        options.FQDN = mkOption {
          type = types.str;
          readOnly = true;
          default = lib.concatStringsSep "." (lib.reverseList (lib.drop 2 _prefix));
          description = "Domain name of this node";
        };
      }
    )
  ];

  records = lib.attrNames (node.getSubOptions [ ]);

  isLabel = name: lib.match "[a-z0-9_-]+|[*]" name != null;

  children =
    node:
    lib.mapAttrs (
      name: lib.throwIfNot (isLabel name) "${node.FQDN}: ${name} is not a record or a valid label"
    ) (removeAttrs node records);

  walk = node: [ node ] ++ lib.concatMap walk (lib.attrValues (children node));
in
{
  options = {
    flake.dns = mkOption {
      type = node;
      default = { };
      description = "Domain name tree";
    };

    dns.node = mkOption {
      type = types.deferredModule;
      description = "Record types";
    };

    dns.nodes = mkOption {
      type = types.listOf types.raw;
      readOnly = true;
      description = "Flattened tree";
    };
  };

  config.dns.nodes = walk config.flake.dns;
}
