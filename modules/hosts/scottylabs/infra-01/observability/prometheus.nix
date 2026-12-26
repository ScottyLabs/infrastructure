{ config, lib, ... }:
let
  inherit (config.dns) hosts nodes;
  port = 9090;

  scrapes = lib.groupBy (scrape: scrape.name) (
    lib.concatMap (node: lib.mapAttrsToList (name: job: { inherit name job node; }) node.METRICS) nodes
  );
in
{
  flake.dns.org.scottylabs.infra-01.METRICS.prometheus = { inherit port; };

  dns.node =
    { config, ... }:
    {
      options.METRICS = lib.mkOption {
        default = { };
        description = "Prometheus scrape jobs for the service";
        type = lib.types.attrsOf (
          lib.types.submodule {
            freeformType = lib.types.attrsOf lib.types.anything;

            options = {
              port = lib.mkOption {
                type = lib.types.port;
                default = config.PROXY.port;
                description = "Port serving the metrics";
              };
              path = lib.mkOption {
                type = lib.types.str;
                default = "/metrics";
                description = "Path serving the metrics";
              };
              scheme = lib.mkOption {
                type = lib.types.enum [
                  "http"
                  "https"
                ];
                default = "http";
                description = "Protocol of the metrics endpoint";
              };
              labels = lib.mkOption {
                type = lib.types.attrsOf lib.types.str;
                default = { };
                description = "Labels added to the metrics";
              };
            };
          }
        );
      };
    };

  flake.modules.nixos.scottylabs-infra-01 =
    { config, host, ... }:

    let
      scrapeConfig =
        job_name: group:
        let
          inherit (lib.head group) job;
          local = lib.all ({ node, ... }: node.HOST == host.HOST) group;
          target =
            { job, node, ... }:
            if job.scheme == "https" then
              node.FQDN
            else
              "${if local then "localhost" else hosts.${node.HOST}.SYSTEM.name}:${toString job.port}";
        in
        removeAttrs job [
          "port"
          "path"
          "labels"
        ]
        // {
          inherit job_name;
          metrics_path = job.path;
          static_configs = map (scrape: {
            targets = [ (target scrape) ];
            inherit (scrape.job) labels;
          }) group;
        };
    in
    {
      services.prometheus = {
        enable = true;
        inherit port;
        checkConfig = "syntax-only";
        # Only allowed over Tailscale
        listenAddress = "0.0.0.0";
        retentionTime = "30d";
        scrapeConfigs = lib.mapAttrsToList scrapeConfig scrapes;
        globalConfig = {
          scrape_interval = "30s";
          evaluation_interval = "30s";
        };
      };

      # Keep out of btrbk snapshots
      disko.devices.disk.main.content.partitions.root.content.subvolumes."@prometheus" = {
        mountpoint = "/var/lib/${config.services.prometheus.stateDir}";
        mountOptions = [
          "compress=zstd"
          "noatime"
        ];
      };
    };
}
