use governance_core::loader::GovernanceData;
use governance_schema::team::TeamFile;
use serde_json::json;

use super::{grouper, identities};
use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let team_groups = grouper::team_groups(data);

    for channel in &data.tech.communication.channels {
        let (Some(slack), Some(name)) = (&channel.slack, &channel.members) else {
            continue;
        };
        let members = data
            .groups
            .get(name)
            .and_then(|group| grouper::team_members(&team_groups, group));

        for username in members.into_iter().flatten() {
            let key = username.replace('-', "_");
            let slack_id = identities::identity_link(&key, "slack_id");
            emit_channel_invite(
                &mut tf,
                &format!("slack_{}_{key}", channel.slug),
                slack,
                &slack_id,
            );
        }
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        let channel_ids = slack_channel_ids(team);

        let all: Vec<&str> = team.team.everyone().collect();

        for (ch_idx, channel_id) in channel_ids.iter().enumerate() {
            for username in &all {
                let key = username.replace('-', "_");
                let slack_id = identities::identity_link(&key, "slack_id");

                emit_channel_invite(
                    &mut tf,
                    &format!("slack_{slug}_ch{ch_idx}_{key}"),
                    channel_id,
                    &slack_id,
                );
            }
        }
    }

    tf
}

fn emit_channel_invite(tf: &mut TfJsonFile, resource_name: &str, channel: &str, user: &str) {
    tf.add_resource(
        "null_resource",
        resource_name,
        json!({
            "triggers": {
                "channel": channel,
                "user": user,
            },
            "provisioner": [
                {
                    "local-exec": {
                        "command": "governance slack-invite --channel ${self.triggers.channel} --user ${self.triggers.user}",
                    },
                },
                {
                    "local-exec": {
                        "when": "destroy",
                        "command": "governance slack-kick --channel ${self.triggers.channel} --user ${self.triggers.user}",
                    },
                },
            ],
        }),
    );
}

fn slack_channel_ids(team: &TeamFile) -> Vec<&str> {
    team.team
        .channels()
        .filter_map(|c| c.slack.as_deref())
        .collect()
}
