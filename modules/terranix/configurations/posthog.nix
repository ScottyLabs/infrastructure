{ config, ... }:
{
  perSystem =
    { pkgs, ... }:
    {
      terranix.terranixConfigurations.posthog = {
        terraformWrapper.package = pkgs.opentofu;
        modules = [
          config.flake.modules.terranix.base
          config.flake.modules.terranix.s3-state
          (
            { config, ... }:
            {
              terraform.backend.s3.key = "services/posthog.tfstate";

              terraform.required_providers.posthog = {
                source = "PostHog/posthog";
                version = "~> 1.0";
              };

              variable.posthog_token.sensitive = true;

              provider.posthog = {
                api_key = "\${var.posthog_token}";
                host = "https://us.posthog.com";
                organization_id = "019303f4-c39e-0000-25b3-e4957563fd6b";
              };

              resource.posthog_proxy_record.v.domain = "v.${config.dns.v.zone}";

              dns.v = {
                name = "v";
                type = "CNAME";
                target = "\${posthog_proxy_record.v.target_cname}";
                comment = "PostHog managed reverse proxy";
              };
            }
          )
        ];
      };
    };
}
