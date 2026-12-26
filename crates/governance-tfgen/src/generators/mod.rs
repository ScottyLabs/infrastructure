pub mod app_store;
pub mod cdn;
pub mod discord;
pub mod email;
pub mod forgejo;
pub mod github;
pub mod google_group_settings;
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

use std::collections::BTreeSet;
use std::sync::LazyLock;

use governance_core::loader::GovernanceData;
use serde_json::json;

use crate::tf_json::TfJsonFile;

static PROJECT_SECRETS: LazyLock<BTreeSet<&str>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../project-secrets.json"))
        .expect("project-secrets.json is a list of names")
});

pub fn generate(
    axis: &str,
    data: &GovernanceData,
) -> Result<Vec<(&'static str, TfJsonFile)>, String> {
    Ok(match axis {
        "keycloak" => vec![
            ("keycloak_groups.tf.json", keycloak::generate_groups(data)),
            (
                "keycloak_memberships.tf.json",
                keycloak::generate_group_memberships(data),
            ),
            ("keycloak_clients.tf.json", keycloak::generate_clients(data)),
        ],
        "forgejo" => vec![
            ("forgejo_repos.tf.json", forgejo::generate_repos(data)),
            ("forgejo_teams.tf.json", forgejo::generate_teams(data)),
            (
                "forgejo_memberships.tf.json",
                forgejo::generate_team_memberships(data),
            ),
            (
                "forgejo_team_repos.tf.json",
                forgejo::generate_team_repos(data),
            ),
            (
                "forgejo_branch_protections.tf.json",
                forgejo::generate_branch_protections(data),
            ),
        ],
        "github" => vec![
            (
                "forgejo_push_mirrors.tf.json",
                forgejo::generate_push_mirrors(data),
            ),
            ("github_repos.tf.json", github::generate_repos(data)),
        ],
        "forgejo_hooks" => vec![
            (
                "forgejo_kennel_webhooks.tf.json",
                forgejo::generate_kennel_webhooks(data),
            ),
            (
                "forgejo_docs_webhooks.tf.json",
                forgejo::generate_docs_webhooks(data),
            ),
            (
                "forgejo_nixbot.tf.json",
                forgejo::generate_nixbot_projects(data),
            ),
        ],
        "openbao" => vec![
            ("openbao.tf.json", openbao::generate_project_policies(data)),
            ("openbao_ci.tf.json", openbao::generate_ci_identities(data)),
        ],
        "google_group_settings" => vec![(
            "google_group_settings.tf.json",
            google_group_settings::generate(data),
        )],
        "google_play" => vec![("google_play.tf.json", google_play::generate(data))],
        "app_store" => vec![("app_store.tf.json", app_store::generate(data))],
        "discord" => vec![("discord.tf.json", discord::generate(data))],
        "slack" => vec![("slack.tf.json", slack::generate(data))],
        "posthog" => vec![("posthog.tf.json", posthog::generate(data))],
        "sentry" => vec![("sentry.tf.json", sentry::generate(data))],
        "litellm" => vec![("litellm.tf.json", litellm::generate(data))],
        "cdn" => vec![("cdn.tf.json", cdn::generate(data))],
        "matrix_bridges" => vec![("matrix_bridges.tf.json", matrix_bridges::generate(data))],
        "email" => vec![("email.tf.json", email::generate(data))],
        "grouper" => vec![("grouper.tf.json", grouper::generate(data)?)],
        other => panic!("unknown axis: {other}"),
    })
}

fn add_secret(tf: &mut TfJsonFile, key: &str, repo: &str, profile: &str, var: &str, value: &str) {
    assert!(
        PROJECT_SECRETS.contains(var),
        "{var} is missing from project-secrets.json"
    );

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
