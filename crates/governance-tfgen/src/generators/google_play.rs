use std::collections::{BTreeMap, BTreeSet};

use governance_core::loader::GovernanceData;
use serde_json::json;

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
        "${{data.external.identity_{}.result.cmu-saml}}@andrew.cmu.edu",
        user_key(username)
    )
}

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.org.org.google_play.is_none() {
        return tf;
    }

    let admins = BTreeSet::from([data.org.org.tech_director.as_str()]);

    // (username, repo) -> (app id, holds lead tier)
    let mut grants: BTreeMap<(&str, &str), (&str, bool)> = BTreeMap::new();

    for team in &data.teams {
        let t = &team.team;

        for repo in &t.group.repos {
            let Some(app) = &repo.features.google_play else {
                continue;
            };

            for lead in &t.group.leads {
                grants.insert((lead, &repo.name), (&app.app_id, true));
            }
            for member in &t.group.members {
                grants
                    .entry((member, &repo.name))
                    .or_insert((&app.app_id, false));
            }
        }

        for project in &t.projects {
            for repo in &project.group.repos {
                let Some(app) = &repo.features.google_play else {
                    continue;
                };

                for lead in t.group.leads.iter().chain(project.group.leads.iter()) {
                    grants.insert((lead, &repo.name), (&app.app_id, true));
                }
                for member in t.group.members.iter().chain(project.group.members.iter()) {
                    grants
                        .entry((member, &repo.name))
                        .or_insert((&app.app_id, false));
                }
            }
        }
    }

    // CAN_MANAGE_PERMISSIONS_GLOBAL already carries every app-level permission
    grants.retain(|(username, _), _| !admins.contains(username));

    let mut users: Vec<&str> = grants.keys().map(|(username, _)| *username).collect();
    users.extend(admins.iter().copied());
    users.sort_unstable();
    users.dedup();

    for &username in &users {
        let global = if admins.contains(username) {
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
        let mut permissions: BTreeSet<&str> = MEMBER_PERMISSIONS.iter().copied().collect();
        if is_lead {
            permissions.extend(LEAD_EXTRA_PERMISSIONS.iter().copied());
        }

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
