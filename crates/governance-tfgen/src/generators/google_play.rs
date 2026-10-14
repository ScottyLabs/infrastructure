use std::collections::{BTreeMap, BTreeSet};

use governance_core::loader::GovernanceData;
use serde_json::json;

use super::identities;
use crate::tf_json::TfJsonFile;

const MEMBER_PERMISSIONS: &[&str] = &[
    "CAN_MANAGE_TRACK_APKS",
    "CAN_MANAGE_TRACK_USERS",
    "CAN_VIEW_APP_QUALITY",
    "CAN_VIEW_NON_FINANCIAL_DATA",
];

const LEAD_EXTRA_PERMISSIONS: &[&str] = &[
    "CAN_MANAGE_APP_CONTENT",
    "CAN_MANAGE_PUBLIC_APKS",
    "CAN_MANAGE_PUBLIC_LISTING",
    "CAN_REPLY_TO_REVIEWS",
];

// The provider rejects an empty global_permissions
const BASELINE_GLOBAL_PERMISSIONS: &[&str] = &["CAN_VIEW_NON_FINANCIAL_DATA_GLOBAL"];

const ADMIN_GLOBAL_PERMISSIONS: &[&str] = &["CAN_MANAGE_PERMISSIONS_GLOBAL"];

fn user_key(username: &str) -> String {
    username.replace('-', "_")
}

fn email(username: &str) -> String {
    format!(
        "{}@andrew.cmu.edu",
        identities::identity_link(&user_key(username), governance_core::keycloak::ANDREW_ID)
    )
}

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.org.org.google_play.is_none() {
        return tf;
    }

    let tech_director = data.org.org.tech_director.as_str();

    let member_perms: BTreeSet<&str> = MEMBER_PERMISSIONS.iter().copied().collect();
    let lead_perms: BTreeSet<&str> = member_perms
        .iter()
        .copied()
        .chain(LEAD_EXTRA_PERMISSIONS.iter().copied())
        .collect();

    // (username, repo) -> (app id, holds lead tier)
    let mut grants: BTreeMap<(&str, &str), (&str, bool)> = BTreeMap::new();

    for team in &data.teams {
        let t = &team.team;

        for repo in &t.group.repos {
            let Some(app) = &repo.features.mobile_app else {
                continue;
            };

            for lead in &t.group.leads {
                if lead.as_str() != tech_director {
                    grants.insert((lead, &repo.name), (&app.google_play, true));
                }
            }
            for member in &t.group.members {
                if member.as_str() != tech_director {
                    grants
                        .entry((member, &repo.name))
                        .or_insert((&app.google_play, false));
                }
            }
        }

        for project in &t.projects {
            for repo in &project.group.repos {
                let Some(app) = &repo.features.mobile_app else {
                    continue;
                };

                for lead in t.group.leads.iter().chain(project.group.leads.iter()) {
                    if lead.as_str() != tech_director {
                        grants.insert((lead, &repo.name), (&app.google_play, true));
                    }
                }
                for member in t.group.members.iter().chain(project.group.members.iter()) {
                    if member.as_str() != tech_director {
                        grants
                            .entry((member, &repo.name))
                            .or_insert((&app.google_play, false));
                    }
                }
            }
        }
    }

    let mut users: Vec<&str> = grants.keys().map(|(username, _)| *username).collect();
    users.push(tech_director);
    users.sort_unstable();
    users.dedup();

    for &username in &users {
        let global = if username == tech_director {
            ADMIN_GLOBAL_PERMISSIONS
        } else {
            BASELINE_GLOBAL_PERMISSIONS
        };

        tf.add_resource(
            "googleplay_user",
            &user_key(username),
            json!({
                "email": email(username),
                "global_permissions": global,
            }),
        );
    }

    for (&(username, repo), &(app_id, is_lead)) in &grants {
        let permissions = if is_lead { &lead_perms } else { &member_perms };

        tf.add_resource(
            "googleplay_app_iam",
            &format!("{}_{}", repo.replace('-', "_"), user_key(username)),
            json!({
                "app_id": app_id,
                "user_id": format!("${{googleplay_user.{}.email}}", user_key(username)),
                "permissions": permissions,
            }),
        );
    }

    tf
}
