use governance_core::org::{cmu, endpoints, services};
use serde_json::{Value, json};

pub struct Provider {
    pub name: &'static str,
    pub source: &'static str,
    pub version: &'static str,
    pub config: Option<fn() -> Value>,
    pub vars: &'static [Var],
}

pub struct Var {
    pub name: &'static str,
    kind: VarKind,
    description: Option<&'static str>,
}

enum VarKind {
    Sensitive,
    Default(&'static str),
    EmptyList,
}

impl Var {
    pub const fn sensitive(name: &'static str) -> Self {
        Self {
            name,
            kind: VarKind::Sensitive,
            description: None,
        }
    }

    pub const fn default(name: &'static str, value: &'static str) -> Self {
        Self {
            name,
            kind: VarKind::Default(value),
            description: None,
        }
    }

    pub const fn empty_list(name: &'static str) -> Self {
        Self {
            name,
            kind: VarKind::EmptyList,
            description: None,
        }
    }

    pub const fn described(self, description: &'static str) -> Self {
        Self {
            description: Some(description),
            ..self
        }
    }

    pub fn decl(&self) -> Value {
        let mut decl = match self.kind {
            VarKind::Sensitive => json!({ "type": "string", "sensitive": true }),
            VarKind::Default(value) => json!({ "type": "string", "default": value }),
            VarKind::EmptyList => json!({ "type": "list(string)", "default": [] }),
        };

        if let Some(description) = self.description {
            decl["description"] = json!(description);
        }

        decl
    }
}

const FORGEJO_URL: Var = Var::default("forgejo_url", services::FORGEJO.base_url);
const FORGEJO_TOKEN: Var = Var::sensitive("forgejo_token");

pub const KEYCLOAK: Provider = Provider {
    name: "keycloak",
    source: "keycloak/keycloak",
    version: "~> 5.0",
    config: Some(|| {
        json!({
            "client_id": "${var.keycloak_client_id}",
            "client_secret": "${var.keycloak_client_secret}",
            "url": "${var.keycloak_url}",
            "realm": "${var.keycloak_realm}",
        })
    }),
    vars: &[
        Var::default("keycloak_url", services::KEYCLOAK.base_url),
        Var::default("keycloak_realm", services::KEYCLOAK.account),
        Var::sensitive("keycloak_client_id"),
        Var::sensitive("keycloak_client_secret"),
    ],
};

pub const FORGEJO: Provider = Provider {
    name: "forgejo",
    source: "svalabs/forgejo",
    version: "~> 1.0",
    config: Some(|| {
        json!({
            "host": "${var.forgejo_url}",
            "api_token": "${var.forgejo_token}",
        })
    }),
    vars: &[FORGEJO_URL, FORGEJO_TOKEN],
};

pub const GITHUB: Provider = Provider {
    name: "github",
    source: "integrations/github",
    version: "~> 6.0",
    config: Some(|| {
        json!({
            "owner": "${var.github_org}",
            "token": "${var.github_token}",
        })
    }),
    vars: &[
        Var::default("github_org", services::GITHUB.account),
        Var::sensitive("github_token"),
    ],
};

pub const RESTAPI: Provider = Provider {
    name: "restapi",
    source: "Mastercard/restapi",
    version: "~> 1.0",
    config: Some(|| {
        json!({
            "uri": "${var.forgejo_url}",
            "write_returns_object": true,
            "headers": {
                "Authorization": "token ${var.forgejo_token}",
                "Content-Type": "application/json",
            },
        })
    }),
    vars: &[FORGEJO_URL, FORGEJO_TOKEN],
};

pub const RANDOM: Provider = Provider {
    name: "random",
    source: "hashicorp/random",
    version: "~> 3.0",
    config: None,
    vars: &[],
};

pub const NULL: Provider = Provider {
    name: "null",
    source: "hashicorp/null",
    version: "~> 3.0",
    config: None,
    vars: &[],
};

pub const VAULT: Provider = Provider {
    name: "vault",
    source: "hashicorp/vault",
    version: "~> 5.0",
    config: Some(|| {
        json!({
            "address": "${var.vault_addr}",
            "auth_login": {
                "path": "auth/approle/login",
                "parameters": {
                    "role_id": "${var.vault_approle_role_id}",
                    "secret_id": "${var.vault_approle_secret_id}",
                },
            },
        })
    }),
    vars: &[
        Var::default("vault_addr", endpoints::OPENBAO),
        Var::sensitive("vault_approle_role_id"),
        Var::sensitive("vault_approle_secret_id"),
    ],
};

pub const LITELLM: Provider = Provider {
    name: "litellm",
    source: "registry.terraform.io/ncecere/litellm",
    version: "~> 2.0",
    config: Some(|| {
        json!({
            "api_base": "${var.litellm_url}",
            "api_key": "${ephemeral.vault_kv_secret_v2.litellm_master_key.data[\"MASTER_KEY\"]}",
        })
    }),
    vars: &[Var::default("litellm_url", endpoints::LITELLM)],
};

pub const DISCORD: Provider = Provider {
    name: "discord",
    source: "Lucky3028/discord",
    version: "~> 2.0",
    config: Some(|| json!({ "token": "${var.discord_token}" })),
    vars: &[Var::sensitive("discord_token")],
};

pub const SENTRY: Provider = Provider {
    name: "sentry",
    source: "jianyuan/sentry",
    version: "~> 0.14.0",
    config: Some(|| {
        json!({
            "token": "${var.sentry_token}",
            "base_url": "${var.sentry_base_url}",
        })
    }),
    vars: &[
        Var::sensitive("sentry_token"),
        Var::default("sentry_base_url", services::SENTRY.base_url),
    ],
};

pub const POSTHOG: Provider = Provider {
    name: "posthog",
    source: "PostHog/posthog",
    version: "~> 1.0",
    config: Some(|| {
        json!({
            "api_key": "${var.posthog_token}",
            "host": services::POSTHOG.base_url,
            "organization_id": services::POSTHOG.account,
        })
    }),
    vars: &[Var::sensitive("posthog_token")],
};

pub const SYNAPSE: Provider = Provider {
    name: "synapse",
    source: "thesuperrl/synapse",
    version: "0.2.0",
    config: Some(|| {
        json!({
            "homeserver_url": "${var.matrix_homeserver_url}",
            "domain": "${var.matrix_domain}",
            "admin_token": "${var.matrix_admin_token}",
            "bridge_command_room_id": "${var.matrix_bridge_command_room_id}",
            "slack_team_id": services::SLACK.account,
            "slack_relay_login_id": "${var.matrix_slack_relay_login_id}",
        })
    }),
    vars: &[
        Var::default("matrix_homeserver_url", services::MATRIX.base_url),
        Var::default("matrix_domain", services::MATRIX.account),
        Var::sensitive("matrix_admin_token"),
        Var::default("matrix_bridge_command_room_id", "").described(
            "Optional Matrix room ID for !discord create-portal when a portal is missing.",
        ),
        Var::default("matrix_slack_relay_login_id", "").described(
            "mautrix-slack relay login ID from `list-logins` after `login app` in @slack",
        ),
    ],
};

pub const GOOGLEPLAY: Provider = Provider {
    name: "googleplay",
    source: "registry.terraform.io/Oliver-Binns/googleplay",
    version: "~> 0.6",
    config: Some(|| {
        json!({
            "developer_id": "${var.googleplay_developer_id}",
            "service_account_json_base64": "${var.googleplay_service_account_json_base64}",
        })
    }),
    vars: &[
        Var::default("googleplay_developer_id", services::GOOGLE_PLAY.account),
        Var::sensitive("googleplay_service_account_json_base64"),
    ],
};

pub const APPLE: Provider = Provider {
    name: "apple",
    source: "registry.terraform.io/AhmedOsman00/apple",
    version: "~> 0.4",
    config: Some(|| {
        json!({
            "issuer_id": "${var.appstore_issuer_id}",
            "api_key": "${var.appstore_key_id}",
            "private_key": "${base64decode(var.appstore_private_key_base64)}",
        })
    }),
    vars: &[
        Var::sensitive("appstore_issuer_id"),
        Var::sensitive("appstore_key_id"),
        Var::sensitive("appstore_private_key_base64"),
    ],
};

pub const GARAGE: Provider = Provider {
    name: "garage",
    source: "registry.terraform.io/jkossis/garage",
    version: "~> 1.0",
    config: Some(|| {
        json!({
            "endpoint": "${var.garage_admin_endpoint}",
            "token": "${var.garage_admin_token}",
        })
    }),
    vars: &[
        Var::default("garage_admin_endpoint", endpoints::GARAGE_ADMIN),
        Var::sensitive("garage_admin_token"),
    ],
};

pub const GOOGLEGROUPS: Provider = Provider {
    name: "googlegroups",
    source: "ap-1/googlegroups",
    version: "~> 0.1",
    config: Some(|| json!({ "exec": { "command": "googlegroups-session" } })),
    vars: &[],
};

pub const CLOUDFLARE: Provider = Provider {
    name: "cloudflare",
    source: "cloudflare/cloudflare",
    version: "~> 5.0",
    config: Some(|| {
        json!({
            "api_token": "${ephemeral.vault_kv_secret_v2.cloudflare_token.data[\"TOKEN\"]}",
        })
    }),
    vars: &[],
};

pub const GROUPER: Provider = Provider {
    name: "grouper",
    source: "ap-1/grouper",
    version: "~> 0.1",
    config: Some(|| {
        json!({
            "url": "${var.grouper_url}",
            "username": "${var.grouper_username}",
            "password": "${ephemeral.vault_kv_secret_v2.grouper_password.data[\"PASSWORD\"]}",
            "time_zone": "America/New_York",
        })
    }),
    vars: &[
        Var::default("grouper_url", services::GROUPER.base_url),
        Var::default("grouper_username", cmu::SERVICE_ACCOUNT),
    ],
};
