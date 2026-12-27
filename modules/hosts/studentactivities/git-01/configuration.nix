{ config, ... }:
{
  flake.dns.edu.cmu.andrew.git-01 = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "studentactivities";
    };
    A = "128.2.24.143";
    CACHE = "git-01.andrew.cmu.edu-2:1NwOA4MRUedHYPB+QKi1AzjFtqzpAJMuRsEMsKDLgF8=";
    METRICS.postgres.port = 9187;
    SECRETS = {
      restic = { };
      pgbackrest = {
        owner = "postgres";
        group = "postgres";
        mode = "0440";
      };
    };
  };

  flake.modules.nixos.studentactivities-git-01 = {
    imports = with config.flake.modules.nixos; [
      campus-cloud
      forgejo
      postgresql
    ];

    system.stateVersion = "27.05";
  };
}
