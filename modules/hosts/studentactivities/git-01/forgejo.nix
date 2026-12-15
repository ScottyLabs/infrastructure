{ config, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.studentactivities-forgejo = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          config.flake.modules.terranix.grouper
          {
            terraform.backend.s3.key = "services/studentactivities-forgejo.tfstate";

            # Grants site admin on git.andrew.cmu.edu through Entra's groups claim
            resource.grouper_group.admins.name = "Apps:Forgejo:Admins";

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
