use governance_core::loader::GovernanceData;
use serde_json::{Map, json};

use crate::tf_json::TfJsonFile;

// OpenBao policy granting each path its capabilities
fn policy<'a>(rules: impl IntoIterator<Item = (String, &'a [&'a str])>) -> String {
    let paths: Map<_, _> = rules
        .into_iter()
        .map(|(path, capabilities)| (path, json!({ "capabilities": capabilities })))
        .collect();
    format!("{:#}", json!({ "path": paths }))
}

fn secretspec_policy(project: &str, profiles: &[&str]) -> String {
    const LIST: &[&str] = &["list"];
    const DATA: &[&str] = &["create", "read", "update", "patch", "delete", "list"];
    const METADATA: &[&str] = &["list", "read", "delete"];

    policy(
        [
            ("secret/metadata/secretspec".to_string(), LIST),
            (format!("secret/metadata/secretspec/{project}"), LIST),
        ]
        .into_iter()
        .chain(profiles.iter().flat_map(|profile| {
            [
                (
                    format!("secret/data/secretspec/{project}/{profile}/*"),
                    DATA,
                ),
                (
                    format!("secret/metadata/secretspec/{project}/{profile}/*"),
                    METADATA,
                ),
            ]
        })),
    )
}

pub fn generate_project_policies(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    for (slug, _) in data.secret_namespaces() {
        add_project_policies(&mut tf, slug);
    }

    tf
}

fn add_project_policies(tf: &mut TfJsonFile, slug: &str) {
    // Members can manage dev and preview profiles
    tf.add_resource(
        "vault_policy",
        &format!("{slug}_dev"),
        json!({
            "name": format!("{slug}-dev"),
            "policy": secretspec_policy(slug, &["dev", "preview"]),
        }),
    );

    // Admins can also manage prod, staging, and ci profiles
    tf.add_resource(
        "vault_policy",
        &format!("{slug}_prod"),
        json!({
            "name": format!("{slug}-prod"),
            "policy": secretspec_policy(slug, &["prod", "staging", "ci"]),
        }),
    );

    // Identity group for project members, linked to dev policy
    tf.add_resource(
        "vault_identity_group",
        &format!("{slug}_members"),
        json!({
            "name": format!("{slug}-members"),
            "type": "external",
            "policies": [format!("{slug}-dev")],
        }),
    );

    tf.add_resource(
        "vault_identity_group_alias",
        &format!("{slug}_members"),
        json!({
            "name": format!("/projects/{slug}"),
            "mount_accessor": "${data.vault_auth_backend.oidc.accessor}",
            "canonical_id": format!("${{vault_identity_group.{slug}_members.id}}"),
        }),
    );

    // Identity group for project admins, linked to prod policy
    tf.add_resource(
        "vault_identity_group",
        &format!("{slug}_admins"),
        json!({
            "name": format!("{slug}-admins"),
            "type": "external",
            "policies": [format!("{slug}-prod")],
        }),
    );

    tf.add_resource(
        "vault_identity_group_alias",
        &format!("{slug}_admins"),
        json!({
            "name": format!("/projects/{slug}/admins"),
            "mount_accessor": "${data.vault_auth_backend.oidc.accessor}",
            "canonical_id": format!("${{vault_identity_group.{slug}_admins.id}}"),
        }),
    );
}

// Aliases match the `repository` claim the ci JWT role keys on
pub fn generate_ci_identities(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let org = &data
        .tech
        .forgejo
        .as_ref()
        .expect("tech.forgejo must be set in tech.yaml")
        .org;

    for (slug, repos) in data
        .secret_namespaces()
        .filter(|(_, repos)| !repos.is_empty())
    {
        tf.add_resource(
            "vault_policy",
            &format!("{slug}_ci"),
            json!({
                "name": format!("ci-{slug}"),
                "policy": policy([(format!("secret/data/secretspec/{slug}/ci/*"), &["read"][..])]),
            }),
        );

        for repo in repos {
            let name = &repo.name;

            tf.add_resource(
                "vault_identity_entity",
                &format!("{name}_ci"),
                json!({
                    "name": format!("ci-{name}"),
                    "policies": [format!("${{vault_policy.{slug}_ci.name}}")],
                }),
            );

            tf.add_resource(
                "vault_identity_entity_alias",
                &format!("{name}_ci"),
                json!({
                    "name": format!("{org}/{name}"),
                    "mount_accessor": "${data.vault_auth_backend.jwt.accessor}",
                    "canonical_id": format!("${{vault_identity_entity.{name}_ci.id}}"),
                }),
            );
        }
    }

    tf
}
