use std::collections::{BTreeMap, BTreeSet};

use governance_schema::team::Repo;

use crate::loader::GovernanceData;

/// Ordered so the highest grant wins
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum AppStoreTier {
    Member,
    Lead,
    Admin,
}

/// Empty when no repo sets `mobile_app.app_store`, otherwise includes the tech director as Admin
pub fn grants(data: &GovernanceData) -> BTreeMap<&str, AppStoreTier> {
    let mut grants = BTreeMap::new();

    for team in &data.teams {
        let t = &team.team;
        let mut projects = t
            .projects
            .iter()
            .filter(|p| has_app(&p.group.repos))
            .peekable();
        if !has_app(&t.group.repos) && projects.peek().is_none() {
            continue;
        }

        grant(&mut grants, &t.leads, AppStoreTier::Lead);
        grant(&mut grants, &t.group.members, AppStoreTier::Member);
        for project in projects {
            grant(&mut grants, &project.group.members, AppStoreTier::Member);
        }
    }

    if !grants.is_empty() {
        grants.insert(data.org.org.tech_director.as_str(), AppStoreTier::Admin);
    }

    grants
}

fn has_app(repos: &[Repo]) -> bool {
    repos.iter().any(|r| {
        r.features
            .mobile_app
            .as_ref()
            .is_some_and(|app| app.app_store.is_some())
    })
}

fn grant<'a>(
    grants: &mut BTreeMap<&'a str, AppStoreTier>,
    users: &'a BTreeSet<String>,
    tier: AppStoreTier,
) {
    for username in users {
        let entry = grants.entry(username.as_str()).or_insert(tier);
        *entry = (*entry).max(tier);
    }
}
