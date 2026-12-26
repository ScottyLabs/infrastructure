{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (config.dns) hosts nodes;

  at = node: {
    zone = node.APEX;
    name = if node.FQDN == node.APEX then "@" else lib.removeSuffix ".${node.APEX}" node.FQDN;
  };

  tunneled =
    node:
    let
      tunnel = hosts.${node.HOST}.TUNNEL;
    in
    {
      ${node.STATE}.dns.${(at node).name} = at node // {
        target = lib.throwIf (
          tunnel == null
        ) "${node.FQDN}: ${node.HOST} has no TUNNEL" "${tunnel.id}.cfargotunnel.com";
        # Tunnel CNAMEs only resolve through the Cloudflare proxy
        proxied = true;
        comment = node.COMMENT;
      };
    };

  written =
    node: lib.mapAttrs (_: records: { dns = lib.mapAttrs (_: r: at node // r) records; }) node.RECORDS;
in
{
  dns.node.options = {
    STATE = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "OpenTofu project that owns this name's public record";
    };

    COMMENT = mkOption {
      type = types.str;
      description = "Comment on the public record";
    };

    RECORDS = mkOption {
      type = types.attrsOf (types.attrsOf (types.attrsOf types.anything));
      default = { };
      description = "Other DNS records keyed by OpenTofu project";
    };
  };

  tofu = lib.mkMerge (
    map tunneled (lib.filter (node: node.STATE != null && node.SPECTRUM == null) nodes)
    ++ map written nodes
  );
}
