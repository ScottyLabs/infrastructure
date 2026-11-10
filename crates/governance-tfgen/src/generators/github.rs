use governance_core::loader::GovernanceData;
use serde_json::json;

use crate::tf_json::TfJsonFile;

pub fn generate_repos(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();
    let tech = &data.tech;
    if tech.github.is_none() {
        return tf;
    }
    let forgejo = tech
        .forgejo
        .as_ref()
        .expect("tech.forgejo required for mirrors");

    for team in &data.teams {
        for repo in team.team.repos() {
            let key = format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_"));
            let source_url = format!("{}/{}/{}", forgejo.url, forgejo.org, repo.name);

            tf.add_resource(
                "github_repository",
                &key,
                json!({
                    "name": repo.name,
                    "description": "READ-ONLY MIRROR",
                    "homepage_url": source_url,
                    "visibility": if repo.private { "private" } else { "public" },
                    "has_issues": false,
                    "has_projects": false,
                    "has_wiki": false,
                    "has_discussions": false,
                    "lifecycle": {
                        "ignore_changes": ["template"],
                    },
                }),
            );

            tf.add_resource(
                "github_repository_deploy_key",
                &format!("{key}_mirror_deploy_key"),
                json!({
                    "repository": format!("${{github_repository.{key}.name}}"),
                    "title": "Forgejo mirror",
                    "key": format!("${{restapi_object.{key}_push_mirror.api_data.public_key}}"),
                    "read_only": false,
                }),
            );

            // GitHub Free has no rulesets on private repos
            if !repo.private {
                tf.add_resource(
                    "github_repository_ruleset",
                    &format!("{key}_ruleset"),
                    json!({
                        "name": "Default",
                        "repository": format!("${{github_repository.{key}.name}}"),
                        "target": "branch",
                        "enforcement": "active",
                        "conditions": {
                            "ref_name": {
                                "include": ["~ALL"],
                                "exclude": [],
                            },
                        },
                        "bypass_actors": [
                            {
                                "actor_id": format!("${{tonumber(element(split(\":\", github_repository_deploy_key.{key}_mirror_deploy_key.id), 1))}}"),
                                "actor_type": "DeployKey",
                                "bypass_mode": "always",
                            },
                        ],
                        "rules": {
                            "creation": true,
                            "update": true,
                            "deletion": true,
                            "non_fast_forward": true,
                            "pull_request": {
                                "required_approving_review_count": 1,
                            },
                        },
                    }),
                );
            }

            tf.add_resource(
                "github_actions_repository_permissions",
                &format!("{key}_actions"),
                json!({
                    "repository": format!("${{github_repository.{key}.name}}"),
                    "enabled": false,
                }),
            );
        }
    }

    tf
}
