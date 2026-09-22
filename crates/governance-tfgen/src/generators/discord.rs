use std::collections::BTreeMap;

use governance_core::loader::GovernanceData;
use governance_schema::team::TeamFile;
use serde_json::json;

use super::identities;
use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let comm = match data.org.org.communication.as_ref() {
        Some(c) if !c.discord_guild_id.is_empty() => c,
        _ => return tf,
    };
    let guild = &comm.discord_guild_id;

    // "Tech" role for all members
    tf.add_resource(
        "discord_role",
        "tech",
        json!({
            "server_id": guild,
            "name": "Tech",
        }),
    );

    // Tech role gives access to hub channel
    tf.add_resource(
        "discord_channel_permission",
        "tech_hub",
        json!({
            "channel_id": comm.discord_hub_channel_id,
            "type": "role",
            "overwrite_id": "${discord_role.tech.id}",
            "allow": 1024,
        }),
    );

    // user_key -> ordered list of role expressions; one resource per user.
    let mut roles_by_user: BTreeMap<String, Vec<String>> = BTreeMap::new();

    // Tech role for everyone
    for username in data.all_members() {
        let key = username.replace('-', "_");
        roles_by_user
            .entry(key)
            .or_default()
            .push("${discord_role.tech.id}".to_string());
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
        let all = team.team.group.all_members().chain(
            team.team
                .projects
                .iter()
                .flat_map(|p| p.group.all_members()),
        );

        for username in all {
            let key = username.replace('-', "_");
            roles_by_user.entry(key).or_default().push(role_ref.clone());
        }
    }

    // "Tech Lead" role for all team and project leads
    tf.add_resource(
        "discord_role",
        "tech_lead",
        json!({
            "server_id": guild,
            "name": "Tech Lead",
        }),
    );
    for lead in data.all_leads() {
        let key = lead.replace('-', "_");
        roles_by_user
            .entry(key)
            .or_default()
            .push("${discord_role.tech_lead.id}".to_string());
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
