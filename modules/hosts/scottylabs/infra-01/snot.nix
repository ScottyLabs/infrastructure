{ config, ... }:
let
  inherit (config.flake.dns.dev.cmu) knot ssh;
in
{
  flake.dns.dev.cmu.knot = {
    HOST = "scottylabs-infra-01";
    PROXY.port = 5555;
    STATE = "snot";
    COMMENT = "snot knot";
    SECRETS.snot-webhook-secret.restartUnits = [ "snot.service" ];
  };

  flake.modules.nixos.scottylabs-infra-01 =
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
          hostname = knot.FQDN;
          listen_addr = knot.PROXY.address;
          owner_did = "did:plc:fvrytycduivujsvng7t4ihgk";
          plc_url = "https://plc.directory";
          push_remote = "git@${ssh.FQDN}";
          users."did:plc:fvrytycduivujsvng7t4ihgk" = "scottylabs";
        };
      };

      scottylabs.backup.sqlite.snot = "/var/lib/snot/snot.db";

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
    };
}
