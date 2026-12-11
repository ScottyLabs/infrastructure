use governance_core::loader::GovernanceData;
use governance_core::org;
use governance_schema::team::Channel;
use serde_json::json;

use crate::tf_json::TfJsonFile;

const ORG_SLUG: &str = "org";

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    for channel in &data.tech.communication.channels {
        emit_channel_pairs(
            &mut tf,
            org::NAME,
            ORG_SLUG,
            Some(channel.name.as_str()),
            Some(channel.slug.as_str()),
            &[Channel {
                slack: channel.slack.clone(),
                discord: channel.discord.clone(),
            }],
        );
    }

    for team in &data.teams {
        let group = &team.team.group;
        emit_channel_pairs(
            &mut tf,
            &group.name,
            &group.slug,
            None,
            None,
            &group.channels,
        );

        for project in &team.team.projects {
            let project_group = &project.group;
            emit_channel_pairs(
                &mut tf,
                &group.name,
                &group.slug,
                Some(project_group.name.as_str()),
                Some(project_group.slug.as_str()),
                &project_group.channels,
            );
        }
    }

    tf
}

fn emit_channel_pairs(
    tf: &mut TfJsonFile,
    team_name: &str,
    team_slug: &str,
    project_name: Option<&str>,
    project_slug: Option<&str>,
    channels: &[Channel],
) {
    for channel in channels {
        if let (Some(slack), Some(discord)) = (&channel.slack, &channel.discord) {
            let resource_name = resource_name(team_slug, project_slug);
            let invite_name = format!("slack_bridge_login_{resource_name}");
            emit_relay_login_invite(tf, &invite_name, slack);

            let mut body = json!({
                "discord_channel_id": discord,
                "slack_channel_id": slack,
                "team_name": team_name,
                "team_slug": team_slug,
                "depends_on": [format!("null_resource.{invite_name}")],
            });
            if let Some(name) = project_name {
                body["project_name"] = json!(name);
            }
            if let Some(slug) = project_slug {
                body["project_slug"] = json!(slug);
            }
            tf.add_resource("synapse_mautrix_slack_link", &resource_name, body);
        }
    }
}

fn resource_name(team_slug: &str, project_slug: Option<&str>) -> String {
    let raw = match project_slug {
        Some(slug) => format!("{team_slug}_{slug}"),
        None => team_slug.to_string(),
    };
    raw.replace('-', "_")
}

fn emit_relay_login_invite(tf: &mut TfJsonFile, resource_name: &str, channel: &str) {
    tf.add_resource(
        "null_resource",
        resource_name,
        json!({
            "triggers": {
                "channel": channel,
            },
            "provisioner": [
                {
                    "local-exec": {
                        "command": "governance slack-join --channel ${self.triggers.channel}",
                    },
                },
                {
                    "local-exec": {
                        "when": "destroy",
                        "command": "governance slack-leave --channel ${self.triggers.channel}",
                    },
                },
            ],
        }),
    );
}
