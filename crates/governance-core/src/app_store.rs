use std::collections::BTreeMap;

use governance_schema::team::{GroupFields, Repo};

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

        if has_app(&t.group.repos) {
            grant_group(&mut grants, &t.group);
        }

        for project in &t.projects {
            if has_app(&project.group.repos) {
                grant_group(&mut grants, &t.group);
                grant_group(&mut grants, &project.group);
            }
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

fn grant_group<'a>(grants: &mut BTreeMap<&'a str, AppStoreTier>, group: &'a GroupFields) {
    let leads = group.leads.iter().map(|u| (u, AppStoreTier::Lead));
    let members = group.members.iter().map(|u| (u, AppStoreTier::Member));

    for (username, tier) in leads.chain(members) {
        let entry = grants.entry(username.as_str()).or_insert(tier);
        *entry = (*entry).max(tier);
    }
}
