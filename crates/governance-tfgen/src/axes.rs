use std::collections::BTreeMap;
use std::ffi::OsString;
use std::io::ErrorKind;
use std::path::Path;

use serde_json::{Map, Value, json};

use crate::tf_json::TfJsonFile;

pub const AXES: &[&str] = &[
    "keycloak",
    "git",
    "openbao",
    "google_groups",
    "google_play",
    "app_store",
    "discord",
    "slack",
    "posthog",
    "sentry",
    "litellm",
    "cdn",
    "matrix_bridges",
    "email",
    "grouper",
];

/// Axes that plan without refreshing every resource
const SKIP_REFRESH: &[&str] = &["discord"];

fn backend_s3(axis: &str) -> Value {
    json!({
        "bucket": "tofu-state",
        "key": format!("governance/{axis}.tfstate"),
        "region": "us-east-1",
        "endpoints": { "s3": "https://s3.scottylabs.org" },
        "skip_credentials_validation": true,
        "skip_requesting_account_id": true,
        "skip_metadata_api_check": true,
        "skip_region_validation": true,
        "use_path_style": true,
    })
}

fn required_provider(name: &str) -> Value {
    match name {
        "keycloak" => json!({ "source": "keycloak/keycloak", "version": "~> 5.0" }),
        "forgejo" => json!({ "source": "svalabs/forgejo", "version": "~> 1.0" }),
        "github" => json!({ "source": "integrations/github", "version": "~> 6.0" }),
        "restapi" => json!({ "source": "Mastercard/restapi", "version": "~> 1.0" }),
        "random" => json!({ "source": "hashicorp/random", "version": "~> 3.0" }),
        "null" => json!({ "source": "hashicorp/null", "version": "~> 3.0" }),
        "vault" => json!({ "source": "hashicorp/vault", "version": "~> 5.0" }),
        "litellm" => {
            json!({ "source": "registry.terraform.io/ncecere/litellm", "version": "~> 2.0" })
        }
        "discord" => json!({ "source": "Lucky3028/discord", "version": "~> 2.0" }),
        "google" => json!({ "source": "hashicorp/google", "version": "~> 5.0" }),
        "sentry" => json!({ "source": "jianyuan/sentry", "version": "~> 0.14.0" }),
        "posthog" => json!({ "source": "PostHog/posthog", "version": "~> 1.0" }),
        "synapse" => json!({ "source": "thesuperrl/synapse", "version": "0.2.0" }),
        "googleplay" => {
            json!({ "source": "registry.terraform.io/Oliver-Binns/googleplay", "version": "~> 0.6" })
        }
        "apple" => {
            json!({ "source": "registry.terraform.io/AhmedOsman00/apple", "version": "~> 0.4" })
        }
        "garage" => {
            json!({ "source": "registry.terraform.io/jkossis/garage", "version": "~> 1.0" })
        }
        "cloudflare" => json!({ "source": "cloudflare/cloudflare", "version": "~> 5.0" }),
        "grouper" => json!({ "source": "ap-1/grouper", "version": "~> 0.1" }),
        other => panic!("unknown provider: {other}"),
    }
}

fn provider_config(name: &str) -> Option<Value> {
    Some(match name {
        "keycloak" => json!({
            "client_id": "${var.keycloak_client_id}",
            "client_secret": "${var.keycloak_client_secret}",
            "url": "${var.keycloak_url}",
            "realm": "${var.keycloak_realm}",
        }),
        "forgejo" => json!({
            "host": "${var.forgejo_url}",
            "api_token": "${var.forgejo_token}",
        }),
        "github" => json!({
            "owner": "${var.github_org}",
            "token": "${var.github_token}",
        }),
        "restapi" => json!({
            "uri": "${var.forgejo_url}",
            "write_returns_object": true,
            "headers": {
                "Authorization": "token ${var.forgejo_token}",
                "Content-Type": "application/json",
            },
        }),
        "vault" => json!({
            "address": "${var.vault_addr}",
            "auth_login": {
                "path": "auth/approle/login",
                "parameters": {
                    "role_id": "${var.vault_approle_role_id}",
                    "secret_id": "${var.vault_approle_secret_id}",
                },
            },
        }),
        "litellm" => json!({
            "api_base": "${var.litellm_url}",
            "api_key": "${ephemeral.vault_kv_secret_v2.litellm_master_key.data[\"MASTER_KEY\"]}",
        }),
        "discord" => json!({ "token": "${var.discord_token}" }),
        "google" => json!({
            "credentials": "${var.google_credentials_json}",
            "project": "${var.google_project_id}",
            "user_project_override": true,
            "billing_project": "${var.google_project_id}",
        }),
        "sentry" => json!({
            "token": "${var.sentry_token}",
            "base_url": "${var.sentry_base_url}",
        }),
        "posthog" => json!({
            "api_key": "${var.posthog_token}",
            "host": "https://us.posthog.com",
            "organization_id": "${var.posthog_organization_id}",
        }),
        "synapse" => json!({
            "homeserver_url": "${var.matrix_homeserver_url}",
            "domain": "${var.matrix_domain}",
            "admin_token": "${var.matrix_admin_token}",
            "bridge_command_room_id": "${var.matrix_bridge_command_room_id}",
            "slack_team_id": "${try(local.matrix_slack_team_id, \"\")}",
            "slack_relay_login_id": "${var.matrix_slack_relay_login_id}",
        }),
        "googleplay" => json!({
            "developer_id": "${var.googleplay_developer_id}",
            "service_account_json_base64": "${var.googleplay_service_account_json_base64}",
        }),
        "apple" => json!({
            "issuer_id": "${var.appstore_issuer_id}",
            "api_key": "${var.appstore_key_id}",
            "private_key": "${base64decode(var.appstore_private_key_base64)}",
        }),
        "garage" => json!({
            "endpoint": "${var.garage_admin_endpoint}",
            "token": "${var.garage_admin_token}",
        }),
        "cloudflare" => json!({
            "api_token": "${ephemeral.vault_kv_secret_v2.cloudflare_token.data[\"TOKEN\"]}",
        }),
        "grouper" => json!({
            "url": "${var.grouper_url}",
            "username": "${var.grouper_username}",
            "password": "${ephemeral.vault_kv_secret_v2.grouper_password.data[\"PASSWORD\"]}",
            "time_zone": "America/New_York",
        }),
        "random" | "null" => return None,
        other => panic!("unknown provider config: {other}"),
    })
}

fn provider_vars(name: &str) -> &'static [&'static str] {
    match name {
        "keycloak" => &[
            "keycloak_url",
            "keycloak_realm",
            "keycloak_client_id",
            "keycloak_client_secret",
        ],
        "forgejo" => &["forgejo_url", "forgejo_token"],
        "github" => &["github_org", "github_token"],
        "restapi" => &["forgejo_url", "forgejo_token"],
        "vault" => &[
            "vault_addr",
            "vault_approle_role_id",
            "vault_approle_secret_id",
        ],
        "litellm" => &["litellm_url"],
        "discord" => &["discord_token"],
        "google" => &["google_credentials_json", "google_project_id"],
        "sentry" => &["sentry_token", "sentry_base_url"],
        "posthog" => &["posthog_token", "posthog_organization_id"],
        "synapse" => &[
            "matrix_homeserver_url",
            "matrix_domain",
            "matrix_admin_token",
            "matrix_bridge_command_room_id",
            "matrix_slack_relay_login_id",
        ],
        "googleplay" => &[
            "googleplay_developer_id",
            "googleplay_service_account_json_base64",
        ],
        "apple" => &[
            "appstore_issuer_id",
            "appstore_key_id",
            "appstore_private_key_base64",
        ],
        "garage" => &["garage_admin_endpoint", "garage_admin_token"],
        "grouper" => &["grouper_url", "grouper_username"],
        "random" | "null" | "cloudflare" => &[],
        other => panic!("unknown provider vars: {other}"),
    }
}

fn variable_decl(name: &str) -> Value {
    let string_default = |d: &str| json!({ "type": "string", "default": d });
    let sensitive = json!({ "type": "string", "sensitive": true });

    match name {
        "github_org" => string_default("ScottyLabs"),
        "github_token" => sensitive,
        "forgejo_token" => sensitive,
        "keycloak_url" => string_default("https://idp.scottylabs.org"),
        "keycloak_realm" => string_default("scottylabs"),
        "keycloak_client_id" => sensitive,
        "keycloak_client_secret" => sensitive,
        "discord_token" => sensitive,
        "google_credentials_json" => sensitive,
        "google_project_id" => string_default("sl-governance"),
        "vault_addr" => string_default("https://secrets.scottylabs.org"),
        "vault_approle_role_id" => sensitive,
        "vault_approle_secret_id" => sensitive,
        "kennel_webhook_url" => string_default("https://kennel.scottylabs.org/webhook"),
        "docs_webhook_url" => string_default("https://webhooks.scottylabs.org/hooks/docs-diagrams"),
        "nixbot_url" => string_default("https://nixbot.scottylabs.org"),
        "atlantis_repos" => json!({
            "type": "list(string)",
            "default": [],
            "description": "Repos atlantis serves, set by infrastructure's atlantis service",
        }),
        "sentry_organization" => string_default("scottylabs"),
        "sentry_token" => sensitive,
        "sentry_base_url" => string_default("https://sentry.io/api/"),
        "posthog_token" => sensitive,
        "posthog_host" => string_default("https://v.scottylabs.org"),
        "posthog_organization_id" => json!({ "type": "string" }),
        "matrix_homeserver_url" => string_default("https://matrix.doggylabs.org"),
        "matrix_domain" => string_default("doggylabs.org"),
        "matrix_admin_token" => sensitive,
        "matrix_bridge_command_room_id" => json!({
            "type": "string",
            "default": "",
            "description": "Optional Matrix room ID for !discord create-portal when a portal is missing.",
        }),
        "matrix_slack_relay_login_id" => json!({
            "type": "string",
            "default": "",
            "description": "mautrix-slack relay login ID from `list-logins` after `login app` in @slack",
        }),
        "googleplay_developer_id" => json!({ "type": "string" }),
        "googleplay_service_account_json_base64" => sensitive,
        "appstore_issuer_id" => sensitive,
        "appstore_key_id" => sensitive,
        "appstore_private_key_base64" => sensitive,
        "garage_admin_endpoint" => string_default("http://127.0.0.1:3903"),
        "garage_admin_token" => sensitive,
        "garage_s3_endpoint" => string_default("https://s3.scottylabs.org"),
        "cdn_base_url" => string_default("https://cdn.scottylabs.org"),
        "litellm_url" => string_default("https://litellm.scottylabs.org"),
        "grouper_url" => {
            string_default("https://grouper.andrew.cmu.edu/grouper-ws/servicesRest/v2_6_000")
        }
        "grouper_username" => string_default("scottylabs-svc"),
        other => panic!("unknown variable: {other}"),
    }
}

pub fn framework(
    axis: &str,
    providers: &[&str],
    extra_vars: &[&str],
    forgejo_url: &str,
) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    let mut required = Map::new();
    for p in providers {
        required.insert((*p).to_string(), required_provider(p));
    }
    tf.set_terraform(json!({
        "backend": { "s3": backend_s3(axis) },
        "required_providers": Value::Object(required),
    }));

    for p in providers {
        if let Some(cfg) = provider_config(p) {
            tf.add_provider(p, cfg);
        }
    }

    let mut vars = std::collections::BTreeSet::new();
    for p in providers {
        vars.extend(provider_vars(p).iter().copied());
    }
    vars.extend(extra_vars.iter().copied());
    for v in vars {
        let decl = if v == "forgejo_url" {
            json!({ "type": "string", "default": forgejo_url })
        } else {
            variable_decl(v)
        };
        tf.add_variable(v, decl);
    }

    tf
}

pub fn add_shared_data(tf: &mut TfJsonFile, name: &str) {
    match name {
        "keycloak_realm" => tf.add_data("keycloak_realm", "this", json!({ "realm": "scottylabs" })),
        "forgejo_organization" => tf.add_data(
            "forgejo_organization",
            "this",
            json!({ "name": "ScottyLabs" }),
        ),
        "vault_auth_backend_oidc" => {
            tf.add_data("vault_auth_backend", "oidc", json!({ "path": "oidc" }))
        }
        "vault_auth_backend_jwt" => {
            tf.add_data("vault_auth_backend", "jwt", json!({ "path": "jwt" }))
        }
        "litellm_master_key" => tf.add_ephemeral(
            "vault_kv_secret_v2",
            "litellm_master_key",
            json!({ "mount": "secret", "name": "infra/litellm-master-key" }),
        ),
        "cloudflare_token" => tf.add_ephemeral(
            "vault_kv_secret_v2",
            "cloudflare_token",
            json!({ "mount": "secret", "name": "infra/cloudflare-governance-email" }),
        ),
        "grouper_password" => tf.add_ephemeral(
            "vault_kv_secret_v2",
            "grouper_password",
            json!({ "mount": "secret", "name": "infra/grouper" }),
        ),
        other => panic!("unknown shared data source: {other}"),
    }
}

#[derive(serde::Serialize)]
struct AtlantisConfig {
    version: u8,
    parallel_plan: bool,
    parallel_apply: bool,
    projects: Vec<AtlantisProject>,
}

#[derive(serde::Serialize)]
struct AtlantisProject {
    name: String,
    dir: String,
    autoplan: Autoplan,
    apply_requirements: [&'static str; 2],
    #[serde(skip_serializing_if = "Option::is_none")]
    workflow: Option<&'static str>,
}

#[derive(serde::Serialize)]
struct Autoplan {
    enabled: bool,
    when_modified: [&'static str; 1],
}

/// Every axis when there is no base to compare against
pub fn changed_axes(head: &Path, base: Option<&Path>) -> std::io::Result<Vec<&'static str>> {
    let Some(base) = base else {
        return Ok(AXES.to_vec());
    };

    let mut changed = Vec::new();
    for &axis in AXES {
        if tf_files(&head.join(axis))? != tf_files(&base.join(axis))? {
            changed.push(axis);
        }
    }

    Ok(changed)
}

/// Ignores the state and plans Atlantis leaves beside the config
fn tf_files(dir: &Path) -> std::io::Result<BTreeMap<OsString, Vec<u8>>> {
    let mut files = BTreeMap::new();
    let entries = match std::fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(e) if e.kind() == ErrorKind::NotFound => return Ok(files),
        Err(e) => return Err(e),
    };

    for entry in entries {
        let entry = entry?;
        let name = entry.file_name();
        if entry.file_type()?.is_file() && name.to_string_lossy().ends_with(".tf.json") {
            files.insert(name, std::fs::read(entry.path())?);
        }
    }

    Ok(files)
}

pub fn atlantis_yaml(autoplan: &[&str]) -> Result<String, serde_saphyr::SerializeError> {
    let config = AtlantisConfig {
        version: 3,
        parallel_plan: true,
        parallel_apply: true,
        projects: AXES
            .iter()
            .map(|ax| AtlantisProject {
                name: (*ax).to_string(),
                dir: format!("generated/tofu/{ax}"),
                autoplan: Autoplan {
                    enabled: autoplan.contains(ax),
                    // Any file in the repo, resolved from the axis dir
                    when_modified: ["../../../**/*"],
                },
                apply_requirements: ["mergeable", "undiverged"],
                workflow: SKIP_REFRESH.contains(ax).then_some("governance-no-refresh"),
            })
            .collect(),
    };

    // Indents lists under their keys, as yamlfmt does
    let mut options = serde_saphyr::SerializerOptions::default();
    options.compact_list_indent = false;
    serde_saphyr::to_string_with_options(&config, options)
}
