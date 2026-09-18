use governance_core::loader::GovernanceData;
use governance_schema::team::GroupFields;

pub fn generate_codeowners(data: &GovernanceData) -> String {
    let td = &data.org.org.tech_director;
    let td_handle = format!("@{td}");
    let global_owners = team_owners(data, "devops", &td_handle);

    let header = [
        "# AUTO-GENERATED".to_string(),
        format!("* {}", global_owners.join(" ")),
        format!("/data/org.toml @{td}"),
    ];

    let teams = data.teams.iter().map(|team| {
        let owners = team_lead_handles_with_global(&team.team.group, &global_owners);
        format!(
            "/data/teams/{}.toml {}",
            team.team.group.slug,
            owners.join(" ")
        )
    });

    let all_leads = all_lead_handles(data, &td_handle);
    let trailer = [
        format!("/tofu/ {}", all_leads.join(" ")),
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
            |t| team_lead_handles(&t.team.group, td_handle),
        )
}

// Returns team leads first, then any global owners not already present.
fn team_lead_handles_with_global(group: &GroupFields, global: &[String]) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    let mut owners: Vec<String> = group.leads.iter().map(|l| format!("@{l}")).collect();
    for o in &owners {
        seen.insert(o.clone());
    }
    for g in global {
        if seen.insert(g.clone()) {
            owners.push(g.clone());
        }
    }
    owners
}

fn team_lead_handles(group: &GroupFields, td_handle: &str) -> Vec<String> {
    let mut owners: Vec<String> = group.leads.iter().map(|l| format!("@{l}")).collect();
    if !owners.iter().any(|o| o == td_handle) {
        owners.push(td_handle.to_string());
    }
    owners
}

// Collects all tech lead Forgejo handles (deduped, sorted, TD always included).
// Used both by CODEOWNERS (/tofu/ line) and atlantis.yaml allowed_owners.
pub fn all_lead_handles(data: &GovernanceData, td_handle: &str) -> Vec<String> {
    use std::collections::BTreeSet;
    let mut seen: BTreeSet<String> = BTreeSet::new();
    for team in &data.teams {
        for lead in &team.team.group.leads {
            seen.insert(format!("@{lead}"));
        }
    }
    if !seen.contains(td_handle) {
        seen.insert(td_handle.to_string());
    }
    seen.into_iter().collect()
}
