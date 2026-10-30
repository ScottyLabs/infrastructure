use governance_core::loader::GovernanceData;

pub fn generate_codeowners(data: &GovernanceData) -> String {
    let org = data
        .tech
        .forgejo
        .as_ref()
        .map_or("ScottyLabs", |f| f.org.as_str());
    let director_paths = [
        r"data/(tech|committees|grouper)\.yaml",
        r"(crates|\.forgejo)/.*",
    ];

    let header = [
        "# AUTO-GENERATED".to_string(),
        // Forgejo applies every matching rule, so this leaves out the director's paths
        format!("!({}) @{org}/devops-leads", director_paths.join("|")),
    ]
    .into_iter()
    .chain(
        director_paths
            .iter()
            .map(|path| format!("{path} @{org}/tech-director")),
    );

    let teams = data.teams.iter().map(|t| {
        let slug = &t.team.group.slug;
        format!(r"data/teams/{slug}\.yaml @{org}/{slug}-leads")
    });

    header
        .chain(teams)
        .chain([String::new()])
        .collect::<Vec<_>>()
        .join("\n")
}
