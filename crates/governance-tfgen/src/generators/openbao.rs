use governance_core::loader::GovernanceData;
use serde_json::json;

use crate::tf_json::TfJsonFile;

fn secretspec_policy(project: &str, profiles: &[&str]) -> String {
    [
        "path \"secret/metadata/secretspec\" {\n  capabilities = [\"list\"]\n}".to_string(),
        format!(
            "path \"secret/metadata/secretspec/{project}\" {{\n  capabilities = [\"list\"]\n}}"
        ),
    ]
    .into_iter()
    .chain(profiles.iter().flat_map(|profile| {
        [
            format!(
                "path \"secret/data/secretspec/{project}/{profile}/*\" {{\n  capabilities = [\"create\", \"read\", \"update\", \"patch\", \"delete\", \"list\"]\n}}"
            ),
            format!(
                "path \"secret/metadata/secretspec/{project}/{profile}/*\" {{\n  capabilities = [\"list\", \"read\", \"delete\"]\n}}"
            ),
        ]
    }))
    .collect::<Vec<_>>()
    .join("\n\n")
}

pub fn generate_project_policies(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    for team in &data.teams {
        if team.team.projects.is_empty() {
            // devops manages its own vault access by hand in openbao.tf
            if team.team.group.slug == "devops" {
                continue;
            }
            add_project_policies(&mut tf, &team.team.group.slug);
        } else {
            for project in &team.team.projects {
                add_project_policies(&mut tf, &project.group.slug);
            }
        }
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
        .org
        .org
        .forgejo
        .as_ref()
        .expect("[org.forgejo] must be set in org.toml")
        .org;

    for repo in data.teams.iter().flat_map(|t| t.team.repos()) {
        let name = &repo.name;

        tf.add_resource(
            "vault_policy",
            &format!("{name}_ci"),
            json!({
                "name": format!("ci-{name}"),
                "policy": format!(
                    "path \"secret/data/secretspec/{name}/ci/*\" {{\n  capabilities = [\"read\"]\n}}"
                ),
            }),
        );

        tf.add_resource(
            "vault_identity_entity",
            &format!("{name}_ci"),
            json!({
                "name": format!("ci-{name}"),
                "policies": [format!("${{vault_policy.{name}_ci.name}}")],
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

    tf
}
