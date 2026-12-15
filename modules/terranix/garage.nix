{
  flake.modules.terranix.garage = {
    terraform.required_providers.garage = {
      source = "registry.terraform.io/jkossis/garage";
      version = "~> 1.0";
    };

    variable.garage_admin_token.sensitive = true;

    provider.garage = {
      endpoint = "http://127.0.0.1:3903";
      token = "\${var.garage_admin_token}";
    };
  };
}
