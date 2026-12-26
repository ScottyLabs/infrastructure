{
  config,
  data,
  inputs,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;

  project =
    node:
    let
      inherit (node.SPECTRUM) worker port target;
    in
    {
      ${node.STATE} =
        { pkgs, ... }:
        {
          resource.cloudflare_worker.${worker} = {
            account_id = data.cloudflareAccount;
            name = worker;
          };

          resource.cloudflare_worker_version.${worker} = {
            account_id = data.cloudflareAccount;
            worker_id = "\${cloudflare_worker.${worker}.id}";
            compatibility_date = "2026-12-21";
            main_module = "index.js";
            modules = [
              {
                name = "index.js";
                content_type = "application/javascript+module";
                content_file = "${inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.spectrum-proxy}/index.js";
              }
            ];
            bindings = [
              {
                name = "INFRA_01";
                type = "vpc_network";
                tunnel_id = config.dns.hosts.${node.HOST}.TUNNEL.id;
              }
              {
                name = "TARGET";
                type = "plain_text";
                text = "127.0.0.1:${toString target}";
              }
            ];
          };

          resource.cloudflare_workers_deployment.${worker} = {
            account_id = data.cloudflareAccount;
            script_name = "\${cloudflare_worker.${worker}.name}";
            strategy = "percentage";
            versions = [
              {
                percentage = 100;
                version_id = "\${cloudflare_worker_version.${worker}.id}";
              }
            ];
          };

          resource.cloudflare_spectrum_application.${worker} = {
            zone_id = config.dns.zones.${node.APEX};
            protocol = "tcp/${toString port}";
            dns = {
              type = "CNAME";
              name = node.FQDN;
            };
            traffic_type = "worker";
            origin_worker_id = "\${cloudflare_worker.${worker}.id}";
            depends_on = [ "cloudflare_workers_deployment.${worker}" ];
          };
        };
    };
in
{
  dns.node.options.SPECTRUM = mkOption {
    default = null;
    description = "TCP proxied to HOST by Cloudflare Spectrum";
    type = types.nullOr (
      types.submodule {
        options = {
          worker = mkOption {
            type = types.str;
            description = "Name of the Cloudflare Worker";
          };
          port = mkOption {
            type = types.port;
            description = "Public port";
          };
          target = mkOption {
            type = types.port;
            description = "Loopback port that accepts the PROXY protocol";
          };
        };
      }
    );
  };

  tofu = lib.mkMerge (map project (lib.filter (node: node.SPECTRUM != null) config.dns.nodes));

  perSystem =
    { helpers, ... }:
    {
      packages.spectrum-proxy = helpers.buildPnpmPackage {
        src = ../hosts/scottylabs/infra-01/spectrum-proxy;
        pname = "spectrum-proxy";
      };
    };
}
