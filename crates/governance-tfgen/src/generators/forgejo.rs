use std::collections::BTreeSet;

use governance_core::loader::GovernanceData;
use governance_schema::team::Repo;
use serde_json::json;

use super::identities;
use crate::tf_json::TfJsonFile;

const DEFAULT_BRANCH: &str = "main";

const NIXBOT_EVAL_CONTEXT: &str = "nixbot/nix-eval";
const NIXBOT_BUILD_CONTEXT: &str = "nixbot/nix-build";
const CI_CONTEXT: &str = "CI / checks*";
const KENNEL_DEPLOY_CONTEXT: &str = "kennel/deploy";
const ATLANTIS_PLAN_CONTEXT: &str = "atlantis/plan";

const TUNABLE_PROTECTION_FIELDS: [&str; 3] = [
    "block_on_official_review_requests",
    "dismiss_stale_approvals",
    "require_signed_commits",
];

fn required_status_checks(repo: &Repo) -> String {
    let mut contexts = vec![NIXBOT_EVAL_CONTEXT];

    if repo.features.lax.is_none() {
        contexts.push(NIXBOT_BUILD_CONTEXT);
    }

    contexts.push(CI_CONTEXT);

    if repo.features.kennel.is_some() {
        contexts.push(KENNEL_DEPLOY_CONTEXT);
    }

    format!(
        "${{concat({}, contains(var.atlantis_repos, \"{}\") ? [\"{ATLANTIS_PLAN_CONTEXT}\"] : [])}}",
        json!(contexts),
        repo.name,
    )
}

pub fn generate_repos(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let Some(forgejo) = &data.tech.forgejo else {
        return tf;
    };

    for team in &data.teams {
        for group in team.team.groups() {
            for repo in &group.repos {
                let resource_name =
                    format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
                let description = repo
                    .description
                    .as_deref()
                    .or(group.description.as_deref())
                    .unwrap_or("");
                let website = repo
                    .url
                    .as_deref()
                    .or(group.public_url.as_deref())
                    .unwrap_or("");

                tf.add_resource(
                    "forgejo_repository",
                    &resource_name,
                    json!({
                        "name": repo.name,
                        "description": description,
                        "website": website,
                        "owner": forgejo.org,
                        "auto_init": true,
                        "default_branch": DEFAULT_BRANCH,
                        "private": repo.private,
                        "topics": repo.topics,
                        "allow_merge_commits": false,
                        "allow_rebase_explicit": false,
                        "allow_rebase": true,
                        "allow_squash_merge": true,
                        "allow_fast_forward_only_merge": true,
                        "default_merge_style": "fast-forward-only",
                        "allow_rebase_update": true,
                        "default_update_style": "rebase",
                        "default_allow_maintainer_edit": true,
                        "default_delete_branch_after_merge": true,
                        "lifecycle": {
                            "ignore_changes": ["clone_addr"],
                        },
                    }),
                );
            }
        }
    }

    tf
}

pub fn generate_teams(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.tech.forgejo.is_none() {
        return tf;
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        let description = team.team.group.name.as_str();

        tf.add_resource(
            "forgejo_team",
            slug,
            json!({
                "name": slug,
                "description": description,
                "organization_id": "${data.forgejo_organization.this.id}",
                "permission": "write",
                "units_map": {
                    "repo.code": "write",
                    "repo.issues": "write",
                    "repo.pulls": "write",
                    "repo.projects": "write",
                },
            }),
        );
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        tf.add_resource(
            "forgejo_team",
            &format!("{slug}_leads"),
            json!({
                "name": format!("{slug}-leads"),
                "description": format!("{} leads", team.team.group.name),
                "organization_id": "${data.forgejo_organization.this.id}",
                "includes_all_repositories": false,
                "can_create_org_repo": false,
                "permission": "admin",
                "units_map": {
                    "repo.code": "admin",
                    "repo.issues": "admin",
                    "repo.pulls": "admin",
                    "repo.releases": "admin",
                    "repo.wiki": "admin",
                    "repo.ext_wiki": "admin",
                    "repo.ext_issues": "admin",
                    "repo.projects": "admin",
                    "repo.packages": "admin",
                    "repo.actions": "admin",
                },
            }),
        );
    }

    // Owns the tech director's paths in CODEOWNERS
    tf.add_resource(
        "forgejo_team",
        "tech_director",
        json!({
            "name": "tech-director",
            "description": "Tech director",
            "organization_id": "${data.forgejo_organization.this.id}",
            "includes_all_repositories": false,
            "can_create_org_repo": false,
            "permission": "read",
            "units_map": {
                "repo.code": "read",
            },
        }),
    );

    tf.add_resource(
        "forgejo_team",
        "tech_leads",
        json!({
            "name": "tech-leads",
            "description": "All tech leads (write access to governance)",
            "organization_id": "${data.forgejo_organization.this.id}",
            "includes_all_repositories": false,
            "can_create_org_repo": false,
            "permission": "write",
            "units_map": {
                "repo.code": "write",
                "repo.issues": "write",
                "repo.pulls": "write",
            },
        }),
    );

    tf
}

pub fn generate_team_memberships(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.tech.forgejo.is_none() {
        return tf;
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        let team_id = format!("${{forgejo_team.{slug}.id}}");

        for username in team.team.everyone() {
            let key = username.replace('-', "_");
            tf.add_resource(
                "forgejo_team_member",
                &format!("{slug}_{key}"),
                json!({
                    "team_id": team_id,
                    "user": identities::identity_link(&key, "cmu-dev"),
                }),
            );
        }
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        for username in &team.team.leads {
            let key = username.replace('-', "_");
            tf.add_resource(
                "forgejo_team_member",
                &format!("{slug}_leads_{key}"),
                json!({
                    "team_id": format!("${{forgejo_team.{slug}_leads.id}}"),
                    "user": identities::identity_link(&key, "cmu-dev"),
                }),
            );
        }
    }

    let director = data.tech_director().replace('-', "_");
    tf.add_resource(
        "forgejo_team_member",
        &format!("tech_director_{director}"),
        json!({
            "team_id": "${forgejo_team.tech_director.id}",
            "user": identities::identity_link(&director, "cmu-dev"),
        }),
    );

    let all_leads: BTreeSet<&str> = data
        .teams
        .iter()
        .flat_map(|t| t.team.leads.iter().map(String::as_str))
        .collect();
    for username in all_leads {
        let key = username.replace('-', "_");
        tf.add_resource(
            "forgejo_team_member",
            &format!("tech_leads_{key}"),
            json!({
                "team_id": "${forgejo_team.tech_leads.id}",
                "user": identities::identity_link(&key, "cmu-dev"),
            }),
        );
    }

    tf
}

pub fn generate_push_mirrors(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let tech = &data.tech;
    let Some(forgejo) = &tech.forgejo else {
        return tf;
    };
    let Some(github) = &tech.github else {
        return tf;
    };
    let github_org = github.org.as_str();

    for team in &data.teams {
        for repo in team.team.repos() {
            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
            let github_ssh_url = format!("git@github.com:{github_org}/{}.git", repo.name);

            let local_name = format!("{key}_mirror_data");
            tf.add_local(
                &local_name,
                json!({
                    "remote_address": github_ssh_url,
                    "interval": "8h0m0s",
                    "sync_on_commit": true,
                    "use_ssh": true,
                }),
            );

            tf.add_resource(
                "restapi_object",
                &format!("{key}_push_mirror"),
                json!({
                    "path": format!("/api/v1/repos/{}/{}/push_mirrors", forgejo.org, repo.name),
                    "data": format!("${{jsonencode(local.{local_name})}}"),
                    "id_attribute": "remote_name",
                    "depends_on": [
                        format!("forgejo_repository.{key}"),
                    ],
                }),
            );
        }
    }

    tf
}

pub fn generate_nixbot_projects(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let Some(forgejo) = &data.tech.forgejo else {
        return tf;
    };

    for team in &data.teams {
        for repo in team.team.repos() {
            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
            tf.add_resource(
                "null_resource",
                &format!("{key}_nixbot"),
                json!({
                    "triggers": {
                        "repo": format!("{}/{}", forgejo.org, repo.name),
                    },
                    "provisioner": [
                        {
                            "local-exec": {
                                "command": "governance nixbot-enable --url ${var.nixbot_url} --repo ${self.triggers.repo}",
                            },
                        },
                    ],
                    "depends_on": [
                        format!("forgejo_repository.{key}"),
                    ],
                }),
            );
        }
    }

    tf
}

pub fn generate_kennel_webhooks(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let Some(forgejo) = &data.tech.forgejo else {
        return tf;
    };

    tf.add_resource(
        "random_password",
        "kennel_webhook_secret",
        json!({ "length": 64, "special": false }),
    );

    for team in &data.teams {
        for repo in team.team.repos() {
            if !repo.features.kennel.is_some() {
                continue;
            }

            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
            let local_name = format!("{key}_kennel_webhook_data");
            let url = match data.secret_namespace_of(&repo.name) {
                Some(ns) => format!("${{var.kennel_webhook_url}}?namespace={ns}"),
                None => "${var.kennel_webhook_url}".to_string(),
            };

            tf.add_local(
                &local_name,
                json!({
                    "type": "forgejo",
                    "active": true,
                    "config": {
                        "url": url,
                        "content_type": "json",
                        "secret": "${random_password.kennel_webhook_secret.result}",
                    },
                    "events": ["push", "pull_request", "delete"],
                }),
            );

            tf.add_resource(
                "restapi_object",
                &format!("{key}_kennel_webhook"),
                json!({
                    "path": format!("/api/v1/repos/{}/{}/hooks", forgejo.org, repo.name),
                    "data": format!("${{jsonencode(local.{local_name})}}"),
                    "id_attribute": "id",
                    "update_method": "PATCH",
                    "depends_on": [
                        format!("forgejo_repository.{key}"),
                    ],
                }),
            );
        }
    }

    tf
}

pub fn generate_docs_webhooks(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let Some(forgejo) = &data.tech.forgejo else {
        return tf;
    };

    for team in &data.teams {
        for repo in team.team.repos() {
            if repo.features.docs.is_none() || repo.name == "documentation" {
                continue;
            }

            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
            let local_name = format!("{key}_docs_webhook_data");

            tf.add_local(
                &local_name,
                json!({
                    "type": "forgejo",
                    "active": true,
                    "config": {
                        "url": "${var.docs_webhook_url}",
                        "content_type": "json",
                    },
                    "events": ["push"],
                }),
            );

            tf.add_resource(
                "restapi_object",
                &format!("{key}_docs_webhook"),
                json!({
                    "path": format!("/api/v1/repos/{}/{}/hooks", forgejo.org, repo.name),
                    "data": format!("${{jsonencode(local.{local_name})}}"),
                    "id_attribute": "id",
                    "update_method": "PATCH",
                    "depends_on": [
                        format!("forgejo_repository.{key}"),
                    ],
                }),
            );
        }
    }

    tf
}

pub fn generate_team_repos(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.tech.forgejo.is_none() {
        return tf;
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        let team_ref = format!("${{forgejo_team.{slug}.id}}");

        for repo in team.team.repos() {
            let key = format!("{}_{}", slug, repo.name.replace('-', "_"));

            tf.add_resource(
                "forgejo_team_repository",
                &key,
                json!({
                    "team_id": team_ref,
                    "repository_id": format!("${{forgejo_repository.{key}.id}}"),
                    "depends_on": [
                        format!("forgejo_repository.{key}"),
                        format!("forgejo_team.{slug}"),
                    ],
                }),
            );
        }
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        for repo in team.team.repos() {
            let repo_name = repo.name.replace('-', "_");
            let repo_key = format!("{slug}_{repo_name}");
            tf.add_resource(
                "forgejo_team_repository",
                &format!("{slug}_leads_{repo_name}"),
                json!({
                    "team_id": format!("${{forgejo_team.{slug}_leads.id}}"),
                    "repository_id": format!("${{forgejo_repository.{repo_key}.id}}"),
                    "depends_on": [
                        format!("forgejo_team_repository.{repo_key}"),
                        format!("forgejo_team.{slug}_leads"),
                    ],
                }),
            );
        }
    }

    tf.add_resource(
        "forgejo_team_repository",
        "tech_leads_governance",
        json!({
            "team_id": "${forgejo_team.tech_leads.id}",
            "repository_id": "${forgejo_repository.devops_governance.id}",
            "depends_on": [
                "forgejo_repository.devops_governance",
                "forgejo_team.tech_leads",
            ],
        }),
    );

    tf
}

pub fn generate_branch_protections(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    if data.tech.forgejo.is_none() {
        return tf;
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        let leads = format!("${{forgejo_team.{slug}_leads.name}}");

        for repo in team.team.repos() {
            let repo_name = repo.name.replace('-', "_");
            let key = format!("{slug}_{repo_name}");
            let leads_access = format!("forgejo_team_repository.{slug}_leads_{repo_name}");

            tf.add_resource(
                "forgejo_branch_protection",
                &format!("{key}_default_branch"),
                json!({
                    "repository_id": format!("${{forgejo_repository.{key}.id}}"),
                    "branch_name": DEFAULT_BRANCH,
                    "enable_push": true,
                    "enable_push_whitelist": true,
                    "push_whitelist_teams": [leads],
                    "push_whitelist_usernames": [],
                    "push_whitelist_deploy_keys": false,
                    "required_approvals": 1,
                    "block_on_rejected_reviews": true,
                    "enable_merge_whitelist": true,
                    "merge_whitelist_teams": [leads],
                    "merge_whitelist_usernames": [],
                    "enable_approvals_whitelist": true,
                    "approvals_whitelist_teams": [leads],
                    "approvals_whitelist_usernames": [],
                    "enable_status_check": true,
                    "status_check_contexts": required_status_checks(repo),
                    "dismiss_stale_approvals": false,
                    "block_on_official_review_requests": false,
                    "block_on_outdated_branch": true,
                    "require_signed_commits": false,
                    "lifecycle": {
                        "ignore_changes": TUNABLE_PROTECTION_FIELDS,
                    },
                    // Forgejo drops allowlisted teams without repo access
                    "depends_on": [leads_access],
                }),
            );
        }
    }

    tf
}
