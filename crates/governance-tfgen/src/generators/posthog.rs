use governance_core::loader::GovernanceData;
use serde_json::json;

use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    for team in &data.teams {
        for repo in team.team.repos().filter(|r| r.features.posthog.is_some()) {
            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));

            tf.add_resource(
                "posthog_project",
                &key,
                json!({
                    "name": repo.name,
                }),
            );

            tf.add_resource(
                "vault_kv_secret_v2",
                &format!("{key}_posthog_key"),
                json!({
                    "mount": "secret",
                    "name": format!("secretspec/{}/prod/POSTHOG_KEY", repo.name),
                    "data_json": format!(
                        "${{jsonencode({{ value = posthog_project.{key}.api_token }})}}"
                    ),
                }),
            );

            tf.add_resource(
                "vault_kv_secret_v2",
                &format!("{key}_posthog_host"),
                json!({
                    "mount": "secret",
                    "name": format!("secretspec/{}/prod/POSTHOG_HOST", repo.name),
                    "data_json": "${jsonencode({ value = var.posthog_host })}",
                }),
            );

            if repo
                .features
                .posthog
                .as_ref()
                .is_some_and(|p| p.server_side)
            {
                tf.add_resource(
                    "posthog_hog_function",
                    &format!("{key}_user_agent"),
                    json!({
                        "project_id": format!("${{posthog_project.{key}.id}}"),
                        "type": "transformation",
                        "template_id": "template-user-agent",
                        "name": "User Agent Populator",
                        // the provider stores null but reads back the template's description
                        "description": "Reads the user agent from the event and sets $browser, $browser_version, $os, $device and $device_type from it.",
                        "inputs_json": json!({ "overrideExisting": { "value": true } }).to_string(),
                        // leave posthog-js (client) events alone, they set their own $browser and $os
                        "filters_json": json!({
                            "properties": [{ "key": "$is_server", "type": "event", "operator": "is_set" }],
                        })
                        .to_string(),
                    }),
                );

                tf.add_resource(
                    "posthog_project_settings",
                    &key,
                    json!({
                        "project_id": format!("${{posthog_project.{key}.id}}"),
                        "anonymize_ips": false,
                    }),
                );
            }
        }
    }

    tf
}
