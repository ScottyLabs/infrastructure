{ data, inputs, ... }:
{
  flake.modules.terranix.spectrum-proxy =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.spectrumProxy;
      package = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.spectrum-proxy;
    in
    {
      options.spectrumProxy = {
        apps = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                zone = lib.mkOption { type = lib.types.str; };
                hostname = lib.mkOption {
                  type = lib.types.str;
                  description = "Public hostname for the Cloudflare Spectrum app.";
                };
                port = lib.mkOption { type = lib.types.port; };
                target = lib.mkOption {
                  type = lib.types.str;
                  description = "Address on infra-01 that accepts PROXY protocol, such as 127.0.0.1:2222.";
                };
              };
            }
          );
          default = { };
          description = "Cloudflare Spectrum apps proxied to infra-01 over its Cloudflare Tunnel (name -> app).";
        };
      };

      config = lib.mkIf (cfg.apps != { }) {
        resource.cloudflare_worker = lib.mapAttrs (name: _: {
          account_id = data.cloudflareAccount;
          inherit name;
        }) cfg.apps;

        resource.cloudflare_worker_version = lib.mapAttrs (name: app: {
          account_id = data.cloudflareAccount;
          worker_id = "\${cloudflare_worker.${name}.id}";
          compatibility_date = "2026-12-21";
          main_module = "index.js";
          modules = [
            {
              name = "index.js";
              content_type = "application/javascript+module";
              content_file = "${package}/index.js";
            }
          ];
          bindings = [
            {
              name = "INFRA_01";
              type = "vpc_network";
              tunnel_id =
                inputs.self.nixosConfigurations.scottylabs-infra-01.config.scottylabs.cloudflared.tunnelId;
            }
            {
              name = "TARGET";
              type = "plain_text";
              text = app.target;
            }
          ];
        }) cfg.apps;

        resource.cloudflare_workers_deployment = lib.mapAttrs (name: _: {
          account_id = data.cloudflareAccount;
          script_name = "\${cloudflare_worker.${name}.name}";
          strategy = "percentage";
          versions = [
            {
              percentage = 100;
              version_id = "\${cloudflare_worker_version.${name}.id}";
            }
          ];
        }) cfg.apps;

        resource.cloudflare_spectrum_application = lib.mapAttrs (name: app: {
          zone_id =
            data.zones.${app.zone} or (throw "spectrumProxy.${name}: zone ${app.zone} is not in zones.nix");
          protocol = "tcp/${toString app.port}";
          dns = {
            type = "CNAME";
            name = app.hostname;
          };
          traffic_type = "worker";
          origin_worker_id = "\${cloudflare_worker.${name}.id}";
          depends_on = [ "cloudflare_workers_deployment.${name}" ];
          # Rejected by Cloudflare on Pro zones
          lifecycle.ignore_changes = [
            "argo_smart_routing"
            "edge_ips"
            "ip_firewall"
            "tls"
          ];
        }) cfg.apps;
      };
    };

  perSystem =
    { helpers, ... }:
    {
      packages.spectrum-proxy = helpers.buildPnpmPackage {
        src = ../hosts/scottylabs/infra-01/spectrum-proxy;
        pname = "spectrum-proxy";
      };
    };
}
