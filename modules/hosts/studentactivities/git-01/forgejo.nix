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
          {
            terraform.backend.s3.key = "services/studentactivities-forgejo.tfstate";

            terraform.required_providers.grouper = {
              source = "ap-1/grouper";
              version = "~> 0.1";
            };

            # TODO: switch to sit-grouper-svc and remove scottylabs-svc admin privilege
            ephemeral.vault_kv_secret_v2.grouper_password = {
              mount = "secret";
              name = "infra/grouper";
            };

            provider.grouper = {
              url = "https://grouper.andrew.cmu.edu/grouper-ws/servicesRest/v2_6_000";
              username = "scottylabs-svc";
              password = "\${ephemeral.vault_kv_secret_v2.grouper_password.data[\"PASSWORD\"]}";
            };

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
