use governance_core::app_store::{self, AppStoreTier};
use governance_core::loader::GovernanceData;
use serde_json::{Map, Value, json};

use crate::tf_json::TfJsonFile;

const MEMBER_ROLES: &[&str] = &["DEVELOPER", "SALES", "CLOUD_MANAGED_APP_DISTRIBUTION"];

const LEAD_ROLES: &[&str] = &[
    "APP_MANAGER",
    "CUSTOMER_SUPPORT",
    "SALES",
    "CLOUD_MANAGED_APP_DISTRIBUTION",
];

const ADMIN_ROLES: &[&str] = &["ADMIN"];

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    let grants = app_store::grants(data);
    if grants.is_empty() {
        return tf;
    }

    let roles: Map<String, Value> = grants
        .iter()
        .map(|(username, tier)| {
            let roles = match tier {
                AppStoreTier::Member => MEMBER_ROLES,
                AppStoreTier::Lead => LEAD_ROLES,
                AppStoreTier::Admin => ADMIN_ROLES,
            };
            (username.replace('-', "_"), json!(roles))
        })
        .collect();

    tf.add_data("apple_users", "all", json!({}));
    tf.add_local("app_store_roles", Value::Object(roles));
    tf.add_local(
        "app_store_identities",
        json!(
            "${{ for k in keys(local.app_store_roles) : k => jsondecode(data.external.identities.result[k]) }}"
        ),
    );
    tf.add_local(
        "app_store_people",
        json!(
            "${{ for k, id in local.app_store_identities : k => { email = lower(id.apple_email), first_name = id.first_name, last_name = id.last_name, roles = local.app_store_roles[k] } }}"
        ),
    );
    tf.add_local(
        "app_store_account_holders",
        json!(
            "${toset([for u in data.apple_users.all.users : lower(u.username) if contains(u.roles, \"ACCOUNT_HOLDER\")])}"
        ),
    );
    tf.add_local(
        "app_store_members",
        json!(
            "${toset([for u in data.apple_users.all.users : lower(u.username) if !contains(u.roles, \"ACCOUNT_HOLDER\")])}"
        ),
    );

    tf.add_resource(
        "apple_user",
        "this",
        json!({
            "for_each": "${{ for k, p in local.app_store_people : k => p if contains(local.app_store_members, p.email) }}",
            "username": "${each.value.email}",
            "roles": "${each.value.roles}",
            "all_apps_visible": true,
            "provisioning_allowed": true,
        }),
    );
    tf.add_resource(
        "apple_user_invitation",
        "this",
        json!({
            "for_each": "${{ for k, p in local.app_store_people : k => p if !contains(local.app_store_members, p.email) && !contains(local.app_store_account_holders, p.email) }}",
            "email": "${each.value.email}",
            "first_name": "${each.value.first_name}",
            "last_name": "${each.value.last_name}",
            "roles": "${each.value.roles}",
            "all_apps_visible": true,
            "provisioning_allowed": true,
        }),
    );

    tf
}
