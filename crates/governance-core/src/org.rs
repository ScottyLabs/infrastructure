pub const NAME: &str = "ScottyLabs";

pub struct Service {
    pub base_url: &'static str,
    pub account: &'static str,
}

pub mod services {
    use super::Service;

    pub const FORGEJO: Service = Service {
        base_url: "https://git.cmu.dev",
        account: "ScottyLabs",
    };

    pub const GITHUB: Service = Service {
        base_url: "https://github.com",
        account: "ScottyLabs",
    };

    pub const KEYCLOAK: Service = Service {
        base_url: "https://idp.scottylabs.org",
        account: "scottylabs",
    };

    pub const GROUPER: Service = Service {
        base_url: "https://grouper.andrew.cmu.edu/grouper-ws/servicesRest/v2_6_000",
        account: "Community:Department:ScottyLabs",
    };

    pub const DISCORD: Service = Service {
        base_url: "https://discord.com/api/v10",
        account: "1353118209024331948",
    };

    pub const SLACK: Service = Service {
        base_url: "https://slack.com/api",
        account: "T03EVH29W",
    };

    pub const MATRIX: Service = Service {
        base_url: "https://matrix.doggylabs.org",
        account: "doggylabs.org",
    };

    pub const SENTRY: Service = Service {
        base_url: "https://sentry.io/api/",
        account: "scottylabs",
    };

    pub const POSTHOG: Service = Service {
        base_url: "https://us.posthog.com",
        account: "019303f4-c39e-0000-25b3-e4957563fd6b",
    };

    pub const GOOGLE_PLAY: Service = Service {
        base_url: "https://play.google.com/console",
        account: "7984360456919420393",
    };
}

pub mod endpoints {
    pub const OAUTH2_PROXY_CALLBACK: &str = "https://oauth.scottylabs.org/oauth2/callback";
    pub const OAUTH2_PROXY_DEV_CALLBACK: &str = "http://localhost:8090/oauth2/callback";
    pub const OPENBAO: &str = "https://secrets.scottylabs.org";
    pub const S3: &str = "https://s3.scottylabs.org";
    pub const GARAGE_S3: &str = "http://127.0.0.1:3900";
    pub const GARAGE_ADMIN: &str = "http://127.0.0.1:3903";
    pub const CDN: &str = "https://cdn.scottylabs.org";
    pub const LITELLM: &str = "https://litellm.scottylabs.org";
    pub const KENNEL_WEBHOOK: &str = "https://kennel.scottylabs.org/webhook";
    pub const DOCS_WEBHOOK: &str = "https://webhooks.scottylabs.org/hooks/docs-diagrams";
    pub const NIXBOT: &str = "https://nixbot.scottylabs.org";
    pub const POSTHOG_PROXY: &str = "https://v.scottylabs.org";
}

pub mod cmu {
    pub const GOOGLE_DOMAIN: &str = "andrew.cmu.edu";
    pub const GROUPER_GOOGLE_GROUPS: &str = "Apps:GoogleApps:andrew.cmu.edu:Groups";
    pub const GOOGLE_GROUPS_ACCOUNT: &str = "scottylabs-svc";
    pub const GROUPER_ACCOUNT: &str = "sl-grouper-svc";

    pub fn address(local: &str) -> String {
        format!("{local}@{GOOGLE_DOMAIN}")
    }
}

pub mod email {
    /// Reserved for infrastructure's own mail
    pub const RESERVED_DOMAINS: [&str; 3] = ["cmu.dev", "scottylabs.org", "scottylabs.dev"];
    pub const CATCH_ALL: &str = "*@scottylabs.org";
    pub const CLOUDFLARE_MX_SUFFIX: &str = ".mx.cloudflare.net";
    pub const CLOUDFLARE_SMTP: &str = "smtp.mx.cloudflare.net";
}
