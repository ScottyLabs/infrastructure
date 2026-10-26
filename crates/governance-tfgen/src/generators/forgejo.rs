use std::collections::BTreeSet;

use governance_core::loader::GovernanceData;
use governance_schema::team::{GroupFields, TeamFile};
use serde_json::json;

use super::identities;
use crate::tf_json::TfJsonFile;

const NIXBOT_TOPIC: &str = "nixbot";
const DEFAULT_BRANCH: &str = "main";
const TUNABLE_PROTECTION_FIELDS: [&str; 5] = [
    "block_on_official_review_requests",
    "dismiss_stale_approvals",
    "enable_status_check",
    "require_signed_commits",
    "status_check_contexts",
];

pub fn generate_repos(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let org = &data.org.org;
    let Some(forgejo) = &org.forgejo else {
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
                let topics: BTreeSet<&str> = repo
                    .topics
                    .iter()
                    .map(String::as_str)
                    .chain([NIXBOT_TOPIC])
                    .collect();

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
                        "private": false,
                        "topics": topics,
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
    if data.org.org.forgejo.is_none() {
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

    for scope in data.teams.iter().flat_map(lead_scopes) {
        tf.add_resource(
            "forgejo_team",
            &scope.key,
            json!({
                "name": scope.name,
                "description": scope.description,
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
    if data.org.org.forgejo.is_none() {
        return tf;
    }

    for team in &data.teams {
        let slug = &team.team.group.slug;
        let team_id = format!("${{forgejo_team.{slug}.id}}");

        let all = team.team.group.all_members().chain(
            team.team
                .projects
                .iter()
                .flat_map(|p| p.group.all_members()),
        );

        for username in all {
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

    for scope in data.teams.iter().flat_map(lead_scopes) {
        let leads_id = format!("${{forgejo_team.{}.id}}", scope.key);
        for username in scope.leads() {
            let key = username.replace('-', "_");
            tf.add_resource(
                "forgejo_team_member",
                &format!("{}_{key}", scope.key),
                json!({
                    "team_id": leads_id,
                    "user": identities::identity_link(&key, "cmu-dev"),
                }),
            );
        }
    }

    let all_leads: BTreeSet<&str> = data
        .teams
        .iter()
        .flat_map(|t| t.team.group.leads.iter().map(String::as_str))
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
    let org = &data.org.org;
    let Some(forgejo) = &org.forgejo else {
        return tf;
    };
    let Some(github) = &org.github else {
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

pub fn generate_kennel_webhooks(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let org = &data.org.org;
    let Some(forgejo) = &org.forgejo else {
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
    let org = &data.org.org;
    let Some(forgejo) = &org.forgejo else {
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
    if data.org.org.forgejo.is_none() {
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

    for scope in data.teams.iter().flat_map(lead_scopes) {
        let leads_ref = format!("${{forgejo_team.{}.id}}", scope.key);
        for repo in scope.group.repos.iter() {
            let repo_key = format!("{}_{}", scope.team_slug, repo.name.replace('-', "_"));
            tf.add_resource(
                "forgejo_team_repository",
                &format!("{}_{}", scope.key, repo.name.replace('-', "_")),
                json!({
                    "team_id": leads_ref,
                    "repository_id": format!("${{forgejo_repository.{repo_key}.id}}"),
                    "depends_on": [
                        format!("forgejo_team_repository.{repo_key}"),
                        format!("forgejo_team.{}", scope.key),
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
    if data.org.org.forgejo.is_none() {
        return tf;
    }

    for team in &data.teams {
        for group in team.team.groups() {
            // every group with repos has a leads team, the tech director at minimum
            let leads = format!("${{forgejo_team.{}_leads.name}}", group.slug);

            for repo in &group.repos {
                let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
                let leads_access = format!(
                    "forgejo_team_repository.{}_leads_{}",
                    group.slug,
                    repo.name.replace('-', "_")
                );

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
                        "enable_status_check": false,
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
    }

    tf
}

struct LeadScope<'a> {
    key: String,
    name: String,
    description: String,
    team_slug: &'a str,
    group: &'a GroupFields,
    team_leads: &'a BTreeSet<String>,
}

impl LeadScope<'_> {
    fn leads(&self) -> impl Iterator<Item = &str> {
        self.team_leads.union(&self.group.leads).map(String::as_str)
    }
}

fn lead_scopes(team: &TeamFile) -> impl Iterator<Item = LeadScope<'_>> {
    let t = &team.team;
    let slug = t.group.slug.as_str();
    std::iter::once(LeadScope {
        key: format!("{slug}_leads"),
        name: format!("{slug}-leads"),
        description: format!("{} leads", t.group.name),
        team_slug: slug,
        group: &t.group,
        team_leads: &t.group.leads,
    })
    .chain(t.projects.iter().map(move |p| LeadScope {
        key: format!("{}_leads", p.group.slug),
        name: format!("{}-leads", p.group.slug),
        description: format!("{} leads", p.group.name),
        team_slug: slug,
        group: &p.group,
        team_leads: &t.group.leads,
    }))
    .filter(|s| !s.group.repos.is_empty())
}
