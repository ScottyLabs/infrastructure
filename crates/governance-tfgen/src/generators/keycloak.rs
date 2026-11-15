use governance_core::loader::GovernanceData;
use governance_schema::team::{GroupFields, OidcClientFeature};
use serde_json::json;

use super::add_secret;
use crate::tf_json::TfJsonFile;

pub fn generate_groups(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.tech.keycloak.is_none() {
        return tf;
    }
    let realm_id = "${data.keycloak_realm.this.id}";
    let projects_id = "${keycloak_group.projects.id}".to_string();

    tf.add_resource(
        "keycloak_group",
        "projects",
        json!({
            "realm_id": realm_id,
            "name": "projects",
        }),
    );

    for team in &data.teams {
        let slug = &team.team.group.slug;

        if team.team.has_team_group() {
            add_group(
                &mut tf,
                realm_id,
                &projects_id,
                &format!("project_{slug}"),
                &team.team.group,
            );
        }

        for project in &team.team.projects {
            let project_slug = &project.group.slug;
            add_group(
                &mut tf,
                realm_id,
                &projects_id,
                &project_group_key(slug, project_slug),
                &project.group,
            );
        }
    }

    tf
}

fn project_group_key(team_slug: &str, project_slug: &str) -> String {
    if project_slug == team_slug {
        format!("project_{team_slug}")
    } else {
        format!("project_{team_slug}_{project_slug}")
    }
}

fn add_group(
    tf: &mut TfJsonFile,
    realm_id: &str,
    parent_id: &str,
    group_key: &str,
    group: &GroupFields,
) {
    tf.add_resource(
        "keycloak_group",
        group_key,
        json!({
            "realm_id": realm_id,
            "parent_id": parent_id,
            "name": group.slug,
        }),
    );

    tf.add_resource(
        "keycloak_group",
        &format!("{group_key}_admins"),
        json!({
            "realm_id": realm_id,
            "parent_id": format!("${{keycloak_group.{group_key}.id}}"),
            "name": "admins",
        }),
    );

    for name in group.oidc_groups() {
        tf.add_resource(
            "keycloak_group",
            &format!("{group_key}_group_{name}"),
            json!({
                "realm_id": realm_id,
                "parent_id": format!("${{keycloak_group.{group_key}.id}}"),
                "name": name,
            }),
        );
    }
}

pub fn generate_group_memberships(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.tech.keycloak.is_none() {
        return tf;
    }
    let realm_id = "${data.keycloak_realm.this.id}";

    let mut emit = |group_key: &str, members: Vec<String>, leads: Vec<String>| {
        let group_id = format!("${{keycloak_group.{group_key}.id}}");
        let admins_id = format!("${{keycloak_group.{group_key}_admins.id}}");

        tf.add_resource(
            "keycloak_group_memberships",
            group_key,
            json!({
                "realm_id": realm_id,
                "group_id": group_id,
                "members": members,
            }),
        );

        tf.add_resource(
            "keycloak_group_memberships",
            &format!("{group_key}_admins"),
            json!({
                "realm_id": realm_id,
                "group_id": admins_id,
                "members": leads,
            }),
        );
    };

    for team in &data.teams {
        let t = &team.team;
        let slug = &t.group.slug;
        let leads: Vec<String> = t.leads.iter().cloned().collect();

        if t.has_team_group() {
            let members = t.all_members().map(String::from).collect();
            emit(&format!("project_{slug}"), members, leads.clone());
        }

        for project in &t.projects {
            let members = t.project_members(project).map(String::from).collect();
            emit(
                &project_group_key(slug, &project.group.slug),
                members,
                leads.clone(),
            );
        }
    }

    tf.add_resource(
        "keycloak_group_memberships",
        "projects",
        json!({
            "realm_id": realm_id,
            "group_id": "${keycloak_group.projects.id}",
            "members": data.all_members().into_iter().map(String::from).collect::<Vec<_>>(),
        }),
    );

    tf
}

pub fn generate_clients(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let Some(keycloak) = &data.tech.keycloak else {
        return tf;
    };
    let realm_id = "${data.keycloak_realm.this.id}";
    let mut needs_realm_management = false;

    for team in &data.teams {
        // Direct repos belong to the team's own group, project repos to theirs
        let team_path = team
            .team
            .has_own_group()
            .then(|| format!("/projects/{}", team.team.group.slug));
        let groups = std::iter::once((&team.team.group, team_path)).chain(
            team.team
                .projects
                .iter()
                .map(|p| (&p.group, Some(format!("/projects/{}", p.group.slug)))),
        );

        for (group, group_path) in groups {
            for (repo, oidc) in group
                .repos
                .iter()
                .filter_map(|r| Some((r, r.features.oidc_client.as_ref()?)))
            {
                let name = repo.name.as_str();
                let key = name.replace('-', "_");
                let staging_key = format!("{key}_staging");
                let dev_key = format!("{key}_dev");
                let staging_id = format!("{name}-staging");
                let dev_id = format!("{name}-dev");
                let admin_key = format!("{key}_admin");

                let clients = [
                    (&key, name, &keycloak.redirect_uri),
                    (&staging_key, staging_id.as_str(), &keycloak.redirect_uri),
                    (&dev_key, dev_id.as_str(), &keycloak.dev_redirect_uri),
                ];
                for (client_key, client_id, redirect) in clients {
                    add_client(&mut tf, realm_id, client_key, client_id, redirect, oidc);
                }

                if oidc.admin {
                    needs_realm_management = true;
                    add_admin_client(&mut tf, realm_id, &admin_key, &format!("{name}-admin"));
                }

                // Preview reuses the staging client
                let profiles = [
                    ("prod", &key, &keycloak.redirect_uri),
                    ("staging", &staging_key, &keycloak.redirect_uri),
                    ("preview", &staging_key, &keycloak.redirect_uri),
                    ("dev", &dev_key, &keycloak.dev_redirect_uri),
                ];
                for (profile, client_key, relay) in profiles {
                    let client = format!("keycloak_openid_client.{client_key}");
                    let secrets = [
                        ("OIDC_CLIENT_ID", format!("{client}.client_id")),
                        ("KEYCLOAK_URL", format!("{:?}", keycloak.url)),
                        ("KEYCLOAK_REALM", format!("{:?}", keycloak.realm)),
                        ("OAUTH_RELAY_URL", format!("{relay:?}")),
                    ];
                    let client_secret = (!oidc.public)
                        .then(|| ("OIDC_CLIENT_SECRET", format!("{client}.client_secret")));
                    // Group paths the app can check against the OIDC groups claim
                    let group_secrets = group_path.as_deref().map(|path| {
                        [
                            ("PROJECT_GROUP", format!("{path:?}")),
                            (
                                "PROJECT_ADMIN_GROUP",
                                format!("{:?}", format!("{path}/admins")),
                            ),
                        ]
                    });

                    let all = secrets
                        .into_iter()
                        .chain(client_secret)
                        .chain(group_secrets.into_iter().flatten());
                    for (var, value) in all {
                        let secret_key = format!("{key}_{profile}_{}", var.to_lowercase());
                        add_secret(&mut tf, &secret_key, name, profile, var, &value);
                    }

                    if oidc.admin {
                        let admin = format!("keycloak_openid_client.{admin_key}");
                        for (suffix, var, field) in [
                            ("admin_client_id", "KEYCLOAK_ADMIN_CLIENT_ID", "client_id"),
                            (
                                "admin_client_secret",
                                "KEYCLOAK_ADMIN_CLIENT_SECRET",
                                "client_secret",
                            ),
                        ] {
                            let secret_key = format!("{key}_{profile}_{suffix}");
                            let value = format!("{admin}.{field}");
                            add_secret(&mut tf, &secret_key, name, profile, var, &value);
                        }
                    }
                }
            }
        }
    }

    if needs_realm_management {
        tf.add_data(
            "keycloak_openid_client",
            "realm_management",
            json!({
                "realm_id": realm_id,
                "client_id": "realm-management",
            }),
        );
    }

    tf
}

fn add_client(
    tf: &mut TfJsonFile,
    realm_id: &str,
    key: &str,
    client_id: &str,
    redirect_uri: &str,
    oidc: &OidcClientFeature,
) {
    let redirect_uris = oidc
        .redirect_uris
        .clone()
        .unwrap_or_else(|| vec![redirect_uri.to_owned()]);
    tf.add_resource(
        "keycloak_openid_client",
        key,
        json!({
            "realm_id": realm_id,
            "client_id": client_id,
            "name": client_id,
            "access_type": if oidc.public { "PUBLIC" } else { "CONFIDENTIAL" },
            "standard_flow_enabled": true,
            "direct_access_grants_enabled": false,
            "pkce_code_challenge_method": "S256",
            "valid_redirect_uris": redirect_uris,
            "web_origins": ["+"],
        }),
    );

    for audience in &oidc.audiences {
        tf.add_resource(
            "keycloak_openid_audience_protocol_mapper",
            &format!("{key}_{}", audience.replace('-', "_")),
            json!({
                "realm_id": realm_id,
                "client_id": format!("${{keycloak_openid_client.{key}.id}}"),
                "name": format!("audience-{audience}"),
                "included_custom_audience": audience,
                "add_to_access_token": true,
                "add_to_id_token": false,
            }),
        );
    }

    tf.add_resource(
        "keycloak_openid_group_membership_protocol_mapper",
        key,
        json!({
            "realm_id": realm_id,
            "client_id": format!("${{keycloak_openid_client.{key}.id}}"),
            "name": "groups",
            "claim_name": "groups",
            "full_path": true,
            "add_to_id_token": true,
            "add_to_access_token": true,
            "add_to_userinfo": true,
        }),
    );
}

fn add_admin_client(tf: &mut TfJsonFile, realm_id: &str, key: &str, client_id: &str) {
    tf.add_resource(
        "keycloak_openid_client",
        key,
        json!({
            "realm_id": realm_id,
            "client_id": client_id,
            "name": client_id,
            "access_type": "CONFIDENTIAL",
            "standard_flow_enabled": false,
            "direct_access_grants_enabled": false,
            "service_accounts_enabled": true,
            "valid_redirect_uris": [],
            "web_origins": [],
        }),
    );

    // Grant admin API access
    tf.add_resource(
        "keycloak_openid_client_default_scopes",
        key,
        json!({
            "realm_id": realm_id,
            "client_id": format!("${{keycloak_openid_client.{key}.id}}"),
            "default_scopes": [
                "acr",
                "basic",
                "email",
                "kc-admin-api",
                "profile",
                "roles",
                "service_account",
                "web-origins",
            ],
        }),
    );

    for role in ["view-users", "manage-users", "view-identity-providers"] {
        tf.add_resource(
            "keycloak_openid_client_service_account_role",
            &format!("{key}_{}", role.replace('-', "_")),
            json!({
                "realm_id": realm_id,
                "service_account_user_id": format!(
                    "${{keycloak_openid_client.{key}.service_account_user_id}}"
                ),
                "client_id": "${data.keycloak_openid_client.realm_management.id}",
                "role": role,
            }),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_client_keeps_shared_redirect_and_has_no_extra_audiences() {
        let mut tf = TfJsonFile::default();
        add_client(
            &mut tf,
            "realm",
            "app",
            "app",
            "https://relay.example/callback",
            &OidcClientFeature::default(),
        );
        let client = &tf.resource["keycloak_openid_client"]["app"];
        assert_eq!(
            client["valid_redirect_uris"],
            json!(["https://relay.example/callback"])
        );
        assert_eq!(client["access_type"], "CONFIDENTIAL");
        assert!(
            !tf.resource
                .contains_key("keycloak_openid_audience_protocol_mapper")
        );
    }

    #[test]
    fn collar_clients_use_loopback_and_access_token_audiences() {
        let oidc: OidcClientFeature = serde_json::from_value(json!({
            "public": true,
            "redirect_uris": ["http://127.0.0.1/callback"],
            "audiences": ["grafana", "collar-broker"],
        }))
        .unwrap();
        let mut tf = TfJsonFile::default();
        for (key, client_id) in [
            ("collar", "collar"),
            ("collar_staging", "collar-staging"),
            ("collar_dev", "collar-dev"),
        ] {
            add_client(
                &mut tf,
                "realm",
                key,
                client_id,
                "https://relay.example/callback",
                &oidc,
            );
            let client = &tf.resource["keycloak_openid_client"][key];
            assert_eq!(
                client["valid_redirect_uris"],
                json!(["http://127.0.0.1/callback"])
            );
            assert_eq!(client["access_type"], "PUBLIC");
            assert_eq!(client["pkce_code_challenge_method"], "S256");
            assert_eq!(client["direct_access_grants_enabled"], false);
            for audience in ["grafana", "collar-broker"] {
                let mapper = &tf.resource["keycloak_openid_audience_protocol_mapper"]
                    [&format!("{key}_{}", audience.replace('-', "_"))];
                assert_eq!(mapper["included_custom_audience"], audience);
                assert_eq!(
                    mapper["client_id"],
                    format!("${{keycloak_openid_client.{key}.id}}")
                );
                assert_eq!(mapper["add_to_access_token"], true);
                assert_eq!(mapper["add_to_id_token"], false);
            }
        }
    }
}
