{
  data,
  inputs,
  lib,
  ...
}:
{
  tofu.backups = {
    cloudflare.token = "terranix-backups";

    resource.cloudflare_r2_bucket =
      lib.mapAttrs
        (_: host: {
          account_id = data.cloudflareAccount;
          name = host.config.scottylabs.backup.bucket;
        })
        (lib.filterAttrs (_: host: host.config.scottylabs.backup.enable) inputs.self.nixosConfigurations);
  };
}
