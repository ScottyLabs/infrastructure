use std::collections::BTreeMap;

use governance_core::loader::GovernanceData;
use governance_core::org::services;
use governance_schema::team::TeamFile;
use serde_json::json;

use super::{grouper, identities};
use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let guild = services::DISCORD.account;
    let team_groups = grouper::team_groups(data);

    let mut roles_by_user: BTreeMap<String, Vec<String>> = BTreeMap::new();

    for (name, group) in &data.groups {
        let Some(role_name) = &group.discord_role else {
            continue;
        };
        let role_key = role_name.to_lowercase().replace(' ', "_");

        tf.add_resource(
            "discord_role",
            &role_key,
            json!({
                "server_id": guild,
                "name": role_name,
            }),
        );

        let role_ref = format!("${{discord_role.{role_key}.id}}");
        let channels = data
            .tech
            .communication
            .channels
            .iter()
            .filter(|c| c.members.as_ref() == Some(name));
        for channel in channels {
            let Some(discord) = &channel.discord else {
                continue;
            };
            tf.add_resource(
                "discord_channel_permission",
                &format!("{role_key}_{}", channel.slug),
                json!({
                    "channel_id": discord,
                    "type": "role",
                    "overwrite_id": role_ref,
                    "allow": 1024,
                }),
            );
        }

        let members = grouper::team_members(&team_groups, group);
        for username in members.into_iter().flatten() {
            let key = username.replace('-', "_");
            roles_by_user.entry(key).or_default().push(role_ref.clone());
        }
    }

    // Per-team roles
    for team in &data.teams {
        let slug = &team.team.group.slug;
        let name = team.team.group.name.as_str();

        tf.add_resource(
            "discord_role",
            slug,
            json!({
                "server_id": guild,
                "name": name,
            }),
        );

        // Team role gives access to all team/project channels
        let role_ref = format!("${{discord_role.{slug}.id}}");
        for (ch_idx, channel_id) in discord_channel_ids(team).into_iter().enumerate() {
            tf.add_resource(
                "discord_channel_permission",
                &format!("{slug}_ch{ch_idx}"),
                json!({
                    "channel_id": channel_id,
                    "type": "role",
                    "overwrite_id": role_ref,
                    "allow": 1024, // VIEW_CHANNEL
                }),
            );
        }

        // All team members, including project members, get the team role
        for username in team.team.everyone() {
            let key = username.replace('-', "_");
            roles_by_user.entry(key).or_default().push(role_ref.clone());
        }
    }

    for (user_key, role_ids) in roles_by_user {
        let role_blocks: Vec<_> = role_ids
            .into_iter()
            .map(|id| json!({ "role_id": id }))
            .collect();
        tf.add_resource(
            "discord_member_roles",
            &user_key,
            json!({
                "server_id": guild,
                "user_id": identities::identity_link(&user_key, "discord_id"),
                "role": role_blocks,
            }),
        );
    }

    tf
}

fn discord_channel_ids(team: &TeamFile) -> Vec<&str> {
    team.team
        .channels()
        .filter_map(|c| c.discord.as_deref())
        .collect()
}
