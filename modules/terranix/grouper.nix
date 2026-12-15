{
  flake.modules.terranix.grouper = {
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
  };
}
