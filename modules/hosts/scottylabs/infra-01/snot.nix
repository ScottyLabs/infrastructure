{ config, data, ... }:
{
  flake.modules.nixos.scottylabs-infra-01-snot =
    {
      config,
      lib,
      inputs,
      ...
    }:

    {
      imports = [ inputs.snot.nixosModules.default ];

      services.snot = {
        enable = true;
        environmentFiles = [ config.sops.secrets.snot-webhook-secret.path ];
        settings = {
          hostname = "knot.cmu.dev";
          listen_addr = "127.0.0.1:${toString data.ports.snot}";
          owner_did = "did:plc:fvrytycduivujsvng7t4ihgk";
          plc_url = "https://plc.directory";
          push_remote = "git@ssh.cmu.dev";
          users."did:plc:fvrytycduivujsvng7t4ihgk" = "scottylabs";
        };
      };

      scottylabs.backup.sqlite.snot = "/var/lib/snot/snot.db";

      sops.secrets.snot-webhook-secret.restartUnits = [ "snot.service" ];

      # Read-only DB access, snot connects as its DynamicUser over the socket
      services.postgresql.ensureUsers = [ { name = "snot"; } ];
      systemd.services.postgresql-setup.postStart = lib.mkAfter ''
        psql --port=${toString config.services.postgresql.settings.port} -d forgejo -c "
          GRANT CONNECT ON DATABASE forgejo TO snot;
          GRANT USAGE ON SCHEMA public TO snot;
          GRANT SELECT ON ALL TABLES IN SCHEMA public TO snot;
          ALTER DEFAULT PRIVILEGES FOR ROLE forgejo IN SCHEMA public GRANT SELECT ON TABLES TO snot;
        "
      '';

      services.caddy.virtualHosts."knot.cmu.dev".extraConfig = ''
        reverse_proxy 127.0.0.1:${toString data.ports.snot}
      '';
    };

  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.snot = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          {
            terraform.backend.s3.key = "services/snot.tfstate";

            dns.knot = {
              name = "knot";
              zone = "cmu.dev";
              tunnel = "scottylabs-infra-01";
              comment = "snot knot";
            };
          }
        ];
      };
    };
}
