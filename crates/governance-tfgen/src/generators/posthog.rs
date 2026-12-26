use governance_core::loader::GovernanceData;
use serde_json::json;

use super::add_secret;
use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    for team in &data.teams {
        for repo in team.team.repos() {
            let Some(posthog) = &repo.features.posthog else {
                continue;
            };

            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));

            tf.add_resource(
                "posthog_project",
                &key,
                json!({
                    "name": repo.name,
                }),
            );

            add_secret(
                &mut tf,
                &format!("{key}_posthog_key"),
                &repo.name,
                "prod",
                "PUBLIC_POSTHOG_KEY",
                &format!("posthog_project.{key}.api_token"),
            );
            add_secret(
                &mut tf,
                &format!("{key}_posthog_host"),
                &repo.name,
                "prod",
                "PUBLIC_POSTHOG_HOST",
                "var.posthog_host",
            );

            if posthog.introspect {
                add_secret(
                    &mut tf,
                    &format!("{key}_posthog_project_id"),
                    &repo.name,
                    "prod",
                    "POSTHOG_PROJECT_ID",
                    &format!("tostring(posthog_project.{key}.id)"),
                );
            }

            if posthog.server_side {
                tf.add_resource(
                    "posthog_hog_function",
                    &format!("{key}_user_agent"),
                    json!({
                        "project_id": format!("${{posthog_project.{key}.id}}"),
                        "type": "transformation",
                        "template_id": "template-user-agent",
                        "name": "User Agent Populator",
                        "enabled": true,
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
