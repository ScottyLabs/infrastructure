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

    let trailer = [
        "/tofu/".to_string(),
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
            |t| lead_handles(&t.team.group),
        )
}

fn team_lead_handles_with_global(group: &GroupFields, global: &[String]) -> Vec<String> {
    let mut owners = lead_handles(group);
    for g in global {
        if !owners.contains(g) {
            owners.push(g.clone());
        }
    }
    owners
}

fn lead_handles(group: &GroupFields) -> Vec<String> {
    group.leads.iter().map(|l| format!("@{l}")).collect()
}
