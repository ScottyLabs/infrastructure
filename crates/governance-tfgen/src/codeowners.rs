use std::collections::BTreeSet;

use governance_core::loader::GovernanceData;

pub fn generate_codeowners(data: &GovernanceData) -> String {
    let td = &data.tech.tech_director;
    let td_handle = format!("@{td}");
    let global_owners = team_owners(data, "devops", &td_handle);

    let header = [
        "# AUTO-GENERATED".to_string(),
        format!("* {}", global_owners.join(" ")),
        format!("/data/tech.yaml @{td}"),
    ];

    let teams = data.teams.iter().map(|team| {
        let owners = team_lead_handles_with_global(&team.team.leads, &global_owners);
        format!(
            "/data/teams/{}.yaml {}",
            team.team.group.slug,
            owners.join(" ")
        )
    });

    let trailer = [
        "/generated/".to_string(),
        format!("/crates/ @{td}"),
        format!("/.forgejo/ @{td}"),
        String::new(),
    ];

    header
        .into_iter()
        .chain(teams)
        .chain(trailer)
        .collect::<Vec<_>>()
        .join("\n")
}

fn team_owners(data: &GovernanceData, slug: &str, td_handle: &str) -> Vec<String> {
    data.teams
        .iter()
        .find(|t| t.team.group.slug == slug)
        .map_or_else(
            || vec![td_handle.to_string()],
            |t| lead_handles(&t.team.leads),
        )
}

fn team_lead_handles_with_global(leads: &BTreeSet<String>, global: &[String]) -> Vec<String> {
    let mut owners = lead_handles(leads);
    for g in global {
        if !owners.contains(g) {
            owners.push(g.clone());
        }
    }
    owners
}

fn lead_handles(leads: &BTreeSet<String>) -> Vec<String> {
    leads.iter().map(|l| format!("@{l}")).collect()
}
