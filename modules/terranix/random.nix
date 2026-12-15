{
  flake.modules.terranix.random = {
    terraform.required_providers.random = {
      source = "hashicorp/random";
      version = "~> 3.0";
    };
  };
}
