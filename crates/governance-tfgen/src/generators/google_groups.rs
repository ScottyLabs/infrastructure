use std::collections::BTreeSet;

use governance_core::loader::GovernanceData;
use governance_schema::team::GoogleGroupKind;
use serde_json::json;

use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let td_only = BTreeSet::from([data.tech_director()]);

    for team in &data.teams {
        for project in &team.team.projects {
            if project.google_groups.is_empty() {
                continue;
            }

            let members: BTreeSet<&str> = team.team.project_members(project).collect();

            for group in project.google_groups.iter().filter(|g| g.manual) {
                let local = group.email.split('@').next().unwrap_or_default();
                let key = local.replace(['-', '.'], "_");
                let managers = match group.kind {
                    GoogleGroupKind::Contact => td_only.clone(),
                    GoogleGroupKind::Discussion | GoogleGroupKind::Announce => &members | &td_only,
                };
                emit_group(&mut tf, &key, &group.email, &members, &managers);
            }
        }
    }

    tf
}

fn emit_group(
    tf: &mut TfJsonFile,
    key: &str,
    email: &str,
    members: &BTreeSet<&str>,
    managers: &BTreeSet<&str>,
) {
    tf.add_data(
        "google_cloud_identity_group_lookup",
        key,
        json!({
            "group_key": {
                "id": email,
            },
        }),
    );

    for username in members.union(managers) {
        let user_key = username.replace('-', "_");
        let roles = if managers.contains(username) {
            json!([{ "name": "MEMBER" }, { "name": "MANAGER" }])
        } else {
            json!([{ "name": "MEMBER" }])
        };

        tf.add_resource(
            "google_cloud_identity_group_membership",
            &format!("{key}_{user_key}"),
            json!({
                "group": format!("${{data.google_cloud_identity_group_lookup.{key}.name}}"),
                "preferred_member_key": {
                    "id": format!("{username}@andrew.cmu.edu"),
                },
                "roles": roles,
            }),
        );
    }
}
