{ config, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.studentactivities-vaultwarden = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.grouper
          {
            terraform.backend.s3.key = "services/studentactivities-vaultwarden.tfstate";

            # Grants access to vault.andrew.cmu.edu's admin panel through Entra's groups claim
            resource.grouper_group.admins.name = "Apps:Vaultwarden:Admins";

            resource.grouper_group_members.admins = {
              group = "\${grouper_group.admins.id}";
              subjects.ldap = [
                "apallati"
                "meribyte"
              ];
            };
          }
        ];
      };
    };
}
