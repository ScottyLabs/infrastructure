{
  tofu.posthog = { config, ... }: {
    terraform.required_providers.posthog = {
      source = "PostHog/posthog";
      version = "~> 1.0";
    };

    credentials.posthog = {
      path = "tofu/posthog";
      readOnly = true;
    };

    provider.posthog = {
      api_key = "\${ephemeral.vault_kv_secret_v2.posthog.data[\"TOKEN\"]}";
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
  };
}
