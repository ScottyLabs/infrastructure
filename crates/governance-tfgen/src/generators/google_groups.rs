use std::collections::BTreeSet;

use governance_core::loader::GovernanceData;
use governance_schema::team::GoogleGroupKind;
use serde_json::json;

use super::identities;
use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let Some(gg) = &data.org.org.google_groups else {
        return tf;
    };

    let td = data.org.org.tech_director.as_str();
    let td_only = BTreeSet::from([td]);

    let devops_leads = data
        .teams
        .iter()
        .filter(|t| t.team.group.slug == "devops")
        .flat_map(|t| t.team.group.leads.iter().map(String::as_str));
    let all_leads = data.all_leads().into_iter().collect();
    let all_members = data.all_members().into_iter().collect();

    // sl-admin (tech director + devops leads)
    emit_group(
        &mut tf,
        "admin",
        &gg.admin,
        &devops_leads.collect(),
        &td_only,
    );
    // sl-ops (tech director + leads)
    emit_group(&mut tf, "ops", &gg.ops, &all_leads, &td_only);
    // sl-tech (everyone)
    emit_group(&mut tf, "tech", &gg.tech, &all_members, &td_only);

    for team in &data.teams {
        for project in &team.team.projects {
            if project.google_groups.is_empty() {
                continue;
            }

            let members: BTreeSet<&str> = team
                .team
                .group
                .all_members()
                .chain(project.group.all_members())
                .collect();

            for group in &project.google_groups {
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
                    "id": format!("{}@andrew.cmu.edu", identities::identity_link(&user_key, governance_core::keycloak::ANDREW_ID)),
                },
                "roles": roles,
            }),
        );
    }
}
