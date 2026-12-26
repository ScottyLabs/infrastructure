{
  flake.modules.terranix.grouper = {
    terraform.required_providers.grouper = {
      source = "ap-1/grouper";
      version = "~> 0.1";
    };

    # TODO: use a read-only account for plans
    credentials.grouper_password.path = "infra/grouper";

    provider.grouper = {
      url = "https://grouper.andrew.cmu.edu/grouper-ws/servicesRest/v2_6_000";
      # TODO: switch to sit-grouper-svc and remove scottylabs-svc admin privilege
      username = "scottylabs-svc";
      password = "\${ephemeral.vault_kv_secret_v2.grouper_password.data[\"PASSWORD\"]}";
    };
  };
}
