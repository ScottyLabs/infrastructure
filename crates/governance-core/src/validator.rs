use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::path::Path;
use std::thread;

use parking_lot::Mutex;

use governance_schema::committees::Role;
use governance_schema::team::{Channel, GoogleGroupKind, GroupFields};

use crate::error::{Issue, ValidationError};
use crate::loader::GovernanceData;

pub fn validate_offline(data: &GovernanceData) -> Vec<Issue> {
    let mut errors = Vec::new();

    validate_team_slugs(data, &mut errors);
    validate_repo_names(data, &mut errors);
    validate_secret_namespaces(data, &mut errors);
    validate_groups(data, &mut errors);
    validate_google_groups(data, &mut errors);
    validate_email(data, &mut errors);
    validate_aliases(data, &mut errors);
    validate_committees(data, &mut errors);

    errors
}

/// Checks against Discord, Slack, and Keycloak
pub fn validate_online(data: &GovernanceData) -> Vec<Issue> {
    let mut errors = Vec::new();

    validate_channels(data, &mut errors);
    validate_identities(data, &mut errors);

    errors
}

fn validate_secret_namespaces(data: &GovernanceData, errors: &mut Vec<Issue>) {
    for team in &data.teams {
        for (ns, repos) in team.team.secret_namespaces() {
            for repo in repos {
                if repo.features.writes_secrets() && repo.name != ns {
                    let error = ValidationError::SecretNamespaceMismatch {
                        repo: repo.name.clone(),
                        policy: ns.to_string(),
                    };
                    errors.push(Issue::at(&team.path, error));
                }
            }
        }
    }

    for team in data.teams.iter().filter(|t| !t.team.projects.is_empty()) {
        for repo in &team.team.group.repos {
            if repo.features.writes_secrets() || repo.features.kennel.is_some() {
                let error = ValidationError::SecretHasNoPolicy {
                    repo: repo.name.clone(),
                    team: team.team.group.slug.clone(),
                };
                errors.push(Issue::at(&team.path, error));
            }
        }
    }
}

fn validate_team_slugs(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let mut seen = HashSet::new();
    for team in &data.teams {
        let team_slug = &team.team.group.slug;
        if !seen.insert(team_slug) {
            errors.push(Issue::at(
                &team.path,
                ValidationError::DuplicateTeamSlug(team_slug.clone()),
            ));
        }

        // A team with no direct repos may share its slug with one primary project
        let mut team_slug_taken = team.team.has_own_group();
        for project in &team.team.projects {
            let slug = &project.group.slug;
            if slug == team_slug && !team_slug_taken {
                team_slug_taken = true;
                continue;
            }

            if !seen.insert(slug) {
                errors.push(Issue::at(
                    &team.path,
                    ValidationError::DuplicateSlug(slug.clone()),
                ));
            }
        }
    }
}

fn validate_repo_names(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let mut seen = HashSet::new();
    for team in &data.teams {
        for repo in team.team.repos() {
            if !seen.insert(&repo.name) {
                errors.push(Issue::at(
                    &team.path,
                    ValidationError::DuplicateRepoName(repo.name.clone()),
                ));
            }
        }
    }
}

fn validate_groups(data: &GovernanceData, errors: &mut Vec<Issue>) {
    for team in &data.teams {
        for group in team.team.groups() {
            validate_leads_not_members(&team.path, &team.team.leads, group, errors);
            validate_oidc_groups(&team.path, group, errors);
        }
    }
}

fn validate_leads_not_members(
    file: &Path,
    leads: &BTreeSet<String>,
    group: &GroupFields,
    errors: &mut Vec<Issue>,
) {
    for member in group.members.intersection(leads) {
        let error = ValidationError::LeadAlsoMember {
            team: group.slug.clone(),
            lead: member.clone(),
        };
        errors.push(Issue::at(file, error));
    }
}

fn slug_valid(name: &str) -> bool {
    !name.is_empty()
        && name
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
}

// Committee, team, and role slugs become Grouper folder and group names
fn validate_committees(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let file = data.dir.join("committees.yaml");

    for (slug, committee) in &data.committees.committees.other {
        let path = format!("committees.{slug}");
        check_committee_slug(&file, &path, slug, errors);
        check_role_slugs(&file, &path, &committee.roles, &["all", "director"], errors);

        for (team_slug, team) in &committee.teams {
            let path = format!("{path}.teams.{team_slug}");
            check_committee_slug(&file, &path, team_slug, errors);
            check_role_slugs(&file, &path, &team.roles, &["all"], errors);
        }
    }
}

fn check_role_slugs(
    file: &Path,
    parent: &str,
    roles: &BTreeMap<String, Role>,
    reserved: &[&str],
    errors: &mut Vec<Issue>,
) {
    for slug in roles.keys() {
        let path = format!("{parent}.roles.{slug}");
        if reserved.contains(&slug.as_str()) {
            errors.push(Issue::at(
                file,
                ValidationError::ReservedCommitteeSlug(path),
            ));
        } else {
            check_committee_slug(file, &path, slug, errors);
        }
    }
}

fn check_committee_slug(file: &Path, path: &str, slug: &str, errors: &mut Vec<Issue>) {
    if !slug_valid(slug) {
        errors.push(Issue::at(
            file,
            ValidationError::InvalidCommitteeSlug(path.to_owned()),
        ));
    }
}

fn validate_oidc_groups(file: &Path, group: &GroupFields, errors: &mut Vec<Issue>) {
    let mut seen = HashSet::new();
    for repo in &group.repos {
        let Some(oidc) = &repo.features.oidc_client else {
            continue;
        };

        for name in &oidc.groups {
            if !slug_valid(name) {
                let error = ValidationError::InvalidOidcGroup {
                    repo: repo.name.clone(),
                    name: name.clone(),
                };
                errors.push(Issue::at(file, error));
                continue;
            }
            if name == "admins" {
                let error = ValidationError::ReservedOidcGroup {
                    repo: repo.name.clone(),
                    name: name.clone(),
                };
                errors.push(Issue::at(file, error));
                continue;
            }
            if !seen.insert(name.as_str()) {
                let error = ValidationError::DuplicateOidcGroup {
                    group: group.slug.clone(),
                    name: name.clone(),
                };
                errors.push(Issue::at(file, error));
            }
        }
    }
}

fn google_group_email_valid(email: &str) -> bool {
    email.strip_suffix("@andrew.cmu.edu").is_some_and(|local| {
        !local.is_empty()
            && local
                .chars()
                .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '.')
    })
}

fn validate_google_groups(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let mut seen: HashSet<String> = data
        .groups
        .keys()
        .map(|name| format!("{name}@andrew.cmu.edu"))
        .collect();

    for team in &data.teams {
        for project in &team.team.projects {
            for group in &project.google_groups {
                if !google_group_email_valid(&group.email) {
                    let error = ValidationError::InvalidGoogleGroup {
                        project: project.group.slug.clone(),
                        email: group.email.clone(),
                    };
                    errors.push(Issue::at(&team.path, error));
                    continue;
                }

                if !seen.insert(group.email.clone()) {
                    errors.push(Issue::at(
                        &team.path,
                        ValidationError::DuplicateGoogleGroup(group.email.clone()),
                    ));
                }
            }
        }
    }
}

// Domains infrastructure sends from
const RESERVED_EMAIL_DOMAINS: [&str; 3] = ["cmu.dev", "scottylabs.org", "scottylabs.dev"];

fn email_sender_valid(from: &str) -> bool {
    from.split_once('@')
        .is_some_and(|(local, domain)| local_part_valid(local) && domain_valid(domain))
}

fn local_part_valid(local: &str) -> bool {
    !local.is_empty()
        && local
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || "._+-".contains(c))
}

fn domain_valid(domain: &str) -> bool {
    domain.contains('.')
        && domain
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || ".-".contains(c))
}

fn validate_email(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let mut seen = HashSet::new();

    let organization_contacts: HashSet<String> = data
        .groups
        .iter()
        .filter(|(_, group)| group.kind == GoogleGroupKind::Contact)
        .map(|(name, _)| format!("{name}@andrew.cmu.edu"))
        .collect();

    for team in &data.teams {
        let projects = team
            .team
            .projects
            .iter()
            .map(|p| (&p.group, p.google_groups.as_slice()));
        let groups = std::iter::once((&team.team.group, [].as_slice())).chain(projects);

        for (group, google_groups) in groups {
            for repo in &group.repos {
                let Some(email) = &repo.features.email else {
                    continue;
                };

                if !email_sender_valid(&email.from) {
                    let error = ValidationError::InvalidEmailSender {
                        repo: repo.name.clone(),
                        from: email.from.clone(),
                    };
                    errors.push(Issue::at(&team.path, error));
                    continue;
                }

                let domain = email.from.split_once('@').map_or("", |(_, d)| d);
                if RESERVED_EMAIL_DOMAINS.contains(&domain) {
                    let error = ValidationError::ReservedEmailDomain {
                        repo: repo.name.clone(),
                        from: email.from.clone(),
                        domain: domain.to_string(),
                    };
                    errors.push(Issue::at(&team.path, error));
                }
                if !seen.insert(email.from.as_str()) {
                    errors.push(Issue::at(
                        &team.path,
                        ValidationError::DuplicateEmailSender(email.from.clone()),
                    ));
                }

                let inbox_is_contact = organization_contacts.contains(&email.inbox)
                    || google_groups
                        .iter()
                        .any(|g| g.email == email.inbox && g.kind == GoogleGroupKind::Contact);
                if !inbox_is_contact {
                    let error = ValidationError::InvalidEmailInbox {
                        repo: repo.name.clone(),
                        inbox: email.inbox.clone(),
                    };
                    errors.push(Issue::at(&team.path, error));
                }
            }
        }
    }
}

fn validate_aliases(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let file = data.dir.join("groups.yaml");

    let senders: HashSet<&str> = data
        .teams
        .iter()
        .flat_map(|t| &t.team.projects)
        .flat_map(|p| &p.group.repos)
        .filter_map(|r| r.features.email.as_ref())
        .map(|e| e.from.as_str())
        .collect();

    let mut seen = HashSet::new();
    for (name, group) in &data.groups {
        if !group.aliases.is_empty() && group.kind != GoogleGroupKind::Contact {
            errors.push(Issue::at(
                &file,
                ValidationError::AliasedGroupNotContact(name.clone()),
            ));
        }

        for alias in &group.aliases {
            let valid = alias == "*@scottylabs.org"
                || alias
                    .split_once('@')
                    .is_some_and(|(local, domain)| local_part_valid(local) && domain_valid(domain));
            if !valid {
                errors.push(Issue::at(
                    &file,
                    ValidationError::InvalidAlias(alias.clone()),
                ));
                continue;
            }
            if !seen.insert(alias) {
                errors.push(Issue::at(
                    &file,
                    ValidationError::DuplicateAlias(alias.clone()),
                ));
            }
            if senders.contains(alias.as_str()) {
                errors.push(Issue::at(
                    &file,
                    ValidationError::AliasIsSender(alias.clone()),
                ));
            }
        }
    }
}

fn validate_channels(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let channels: Vec<&Channel> = data.teams.iter().flat_map(|t| t.team.channels()).collect();
    if channels.is_empty() {
        return;
    }

    let has_discord = channels.iter().any(|c| c.discord.is_some());
    let has_slack = channels.iter().any(|c| c.slack.is_some());

    let discord_token = std::env::var("DISCORD_TOKEN").ok();
    let slack_token = std::env::var("SLACK_TOKEN").ok();

    if has_discord && discord_token.is_none() {
        errors.push(ValidationError::MissingDiscordToken.into());
    }
    if has_slack && slack_token.is_none() {
        errors.push(ValidationError::MissingSlackToken.into());
    }
    if (has_discord && discord_token.is_none()) || (has_slack && slack_token.is_none()) {
        return;
    }

    let collected_errors: Mutex<Vec<ValidationError>> = Mutex::new(Vec::new());

    thread::scope(|s| {
        for channel in &channels {
            if let (Some(id), Some(token)) = (&channel.discord, &discord_token) {
                let id = id.clone();
                let token = token.clone();
                let errs = &collected_errors;
                s.spawn(move || {
                    if let Err(e) = check_discord_channel(&id, &token) {
                        errs.lock().push(e);
                    }
                });
            }
            if let (Some(id), Some(token)) = (&channel.slack, &slack_token) {
                let id = id.clone();
                let token = token.clone();
                let errs = &collected_errors;
                s.spawn(move || {
                    if let Err(e) = check_slack_channel(&id, &token) {
                        errs.lock().push(e);
                    }
                });
            }
        }
    });

    errors.extend(collected_errors.into_inner().into_iter().map(Issue::from));
}

fn check_discord_channel(channel_id: &str, token: &str) -> Result<(), ValidationError> {
    let url = format!("https://discord.com/api/v10/channels/{channel_id}");
    let response = ureq::get(&url)
        .header("Authorization", &format!("Bot {token}"))
        .call();

    match response {
        Ok(_) => Ok(()),
        Err(ureq::Error::StatusCode(400 | 404)) => Err(ValidationError::DiscordChannelNotFound {
            channel_id: channel_id.to_string(),
        }),
        Err(e) => Err(ValidationError::DiscordApiError(format!(
            "channel {channel_id}: {e}"
        ))),
    }
}

fn check_slack_channel(channel_id: &str, token: &str) -> Result<(), ValidationError> {
    let url = format!("https://slack.com/api/conversations.info?channel={channel_id}");
    let mut response = ureq::get(&url)
        .header("Authorization", &format!("Bearer {token}"))
        .call()
        .map_err(|e| ValidationError::SlackApiError(format!("channel {channel_id}: {e}")))?;

    let body: serde_json::Value = response
        .body_mut()
        .read_json()
        .map_err(|e| ValidationError::SlackApiError(format!("failed to parse response: {e}")))?;

    if body["ok"].as_bool() == Some(true) {
        Ok(())
    } else {
        Err(ValidationError::SlackChannelNotFound {
            channel_id: channel_id.to_string(),
        })
    }
}

fn validate_identities(data: &GovernanceData, errors: &mut Vec<Issue>) {
    let Some(keycloak_conf) = &data.tech.keycloak else {
        return;
    };

    let client_id = std::env::var("KEYCLOAK_CLIENT_ID");
    let client_secret = std::env::var("KEYCLOAK_CLIENT_SECRET");
    let (Ok(client_id), Ok(client_secret)) = (client_id, client_secret) else {
        errors.push(ValidationError::MissingKeycloakCredentials.into());
        return;
    };

    let kc = match crate::keycloak::KeycloakClient::connect(
        &keycloak_conf.url,
        &keycloak_conf.realm,
        &client_id,
        &client_secret,
    ) {
        Ok(kc) => kc,
        Err(e) => {
            errors.push(ValidationError::KeycloakApiError(e).into());
            return;
        }
    };

    let tech = &data.tech;
    let mut required_providers: Vec<&str> = Vec::new();
    if tech.forgejo.is_some() {
        required_providers.push("cmu-dev");
    }
    if tech
        .communication
        .as_ref()
        .is_some_and(|c| !c.discord_guild_id.is_empty())
    {
        required_providers.push("discord");
    }
    if tech
        .communication
        .as_ref()
        .is_some_and(|c| !c.slack_workspace.is_empty())
    {
        required_providers.push("slack");
    }

    let apple_users = crate::app_store::grants(data);
    let mut members = data.all_members();
    members.extend(apple_users.keys().copied());
    members.sort_unstable();
    members.dedup();

    let collected_errors: Mutex<Vec<ValidationError>> = Mutex::new(Vec::new());

    thread::scope(|s| {
        for username in &members {
            let kc = &kc;
            let required = &required_providers;
            let errs = &collected_errors;
            let needs_apple = apple_users.contains_key(username);

            s.spawn(move || match kc.lookup_identity_links(username) {
                Ok(links) => {
                    for provider in required {
                        if !links.contains_key(*provider) {
                            errs.lock().push(ValidationError::MissingIdentityLink {
                                user: username.to_string(),
                                provider: provider.to_string(),
                            });
                        }
                    }

                    if !links.contains_key(crate::keycloak::ANDREW_ID) {
                        errs.lock().push(ValidationError::NotInCmuLdap {
                            user: username.to_string(),
                        });
                    }

                    if needs_apple {
                        let error = match links.get("apple_email") {
                            None => Some(ValidationError::MissingIdentityLink {
                                user: username.to_string(),
                                provider: "apple".to_string(),
                            }),
                            Some(email) if email.ends_with("@privaterelay.appleid.com") => {
                                Some(ValidationError::PrivateRelayAppleEmail {
                                    user: username.to_string(),
                                })
                            }
                            Some(_) => None,
                        };
                        errs.lock().extend(error);
                    }
                }
                Err(e) => {
                    if e.contains("no keycloak user found") {
                        errs.lock().push(ValidationError::KeycloakUserNotFound {
                            user: username.to_string(),
                        });
                    } else {
                        errs.lock().push(ValidationError::KeycloakApiError(e));
                    }
                }
            });
        }
    });

    errors.extend(collected_errors.into_inner().into_iter().map(Issue::from));
}
