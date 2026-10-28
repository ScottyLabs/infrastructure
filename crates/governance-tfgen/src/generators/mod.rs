pub mod app_store;
pub mod cdn;
pub mod discord;
pub mod email;
pub mod forgejo;
pub mod github;
pub mod google_groups;
pub mod google_play;
pub mod grouper;
pub mod identities;
pub mod keycloak;
pub mod litellm;
pub mod matrix_bridges;
pub mod openbao;
pub mod posthog;
pub mod sentry;
pub mod slack;

use serde_json::json;

use crate::tf_json::TfJsonFile;

// New vars must be allowed in infrastructure's `governance_project_secrets`
fn add_secret(tf: &mut TfJsonFile, key: &str, repo: &str, profile: &str, var: &str, value: &str) {
    tf.add_resource(
        "vault_kv_secret_v2",
        key,
        json!({
            "mount": "secret",
            "name": format!("secretspec/{repo}/{profile}/{var}"),
            "data_json": format!("${{jsonencode({{ value = {value} }})}}"),
        }),
    );
}
