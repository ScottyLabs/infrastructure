use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use governance_schema::team::{GroupFields, Repo, TeamFile};
use governance_schema::tech::{TechConfig, TechFile};

use crate::error::GovernanceError;

/// Loaded and normalized data, which `governance generate` also writes to `data.json`
#[derive(serde::Serialize)]
pub struct GovernanceData {
    pub tech: TechConfig,
    pub teams: Vec<TeamFile>,
}

impl GovernanceData {
    pub fn load(data_dir: &Path) -> Result<Self, GovernanceError> {
        let mut tech = load_tech(data_dir)?;
        let mut teams = load_teams(data_dir)?;
        normalize_usernames(&mut tech, &mut teams);

        for team in &mut teams {
            team.team.leads.insert(tech.tech_director.clone());
        }

        Ok(Self { tech, teams })
    }

    pub fn all_members(&self) -> Vec<&str> {
        let mut members: Vec<&str> = self.teams.iter().flat_map(|t| t.team.everyone()).collect();
        members.sort_unstable();
        members.dedup();
        members
    }

    pub fn all_leads(&self) -> Vec<&str> {
        let mut leads: Vec<&str> = self
            .teams
            .iter()
            .flat_map(|t| t.team.leads.iter().map(String::as_str))
            .collect();
        leads.sort_unstable();
        leads.dedup();
        leads
    }

    /// Project slugs, or the team slug for a team without projects
    pub fn secret_namespaces(&self) -> impl Iterator<Item = (&str, &[Repo])> {
        self.teams.iter().flat_map(|team| {
            let groups: Vec<&GroupFields> = if team.team.projects.is_empty() {
                vec![&team.team.group]
            } else {
                team.team.projects.iter().map(|p| &p.group).collect()
            };

            groups
                .into_iter()
                .map(|g| (g.slug.as_str(), g.repos.as_slice()))
        })
    }

    pub fn secret_namespace_of(&self, repo: &str) -> Option<&str> {
        self.secret_namespaces()
            .find(|(_, repos)| repos.iter().any(|r| r.name == repo))
            .map(|(slug, _)| slug)
    }
}

fn load_tech(data_dir: &Path) -> Result<TechConfig, GovernanceError> {
    let path = data_dir.join("tech.yaml");
    if !path.exists() {
        return Err(GovernanceError::MissingTechFile(data_dir.to_path_buf()));
    }
    let content = std::fs::read_to_string(&path).map_err(|e| GovernanceError::ReadFile {
        path: path.clone(),
        source: e,
    })?;
    serde_saphyr::from_str::<TechFile>(&content)
        .map(|file| file.tech)
        .map_err(|e| GovernanceError::ParseYaml { path, source: e })
}

fn load_teams(data_dir: &Path) -> Result<Vec<TeamFile>, GovernanceError> {
    let teams_dir = data_dir.join("teams");
    if !teams_dir.exists() {
        return Err(GovernanceError::NoTeamFiles(teams_dir));
    }

    let mut entries: Vec<PathBuf> = std::fs::read_dir(&teams_dir)
        .map_err(|e| GovernanceError::ReadFile {
            path: teams_dir.clone(),
            source: e,
        })?
        .filter_map(Result::ok)
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|ext| ext == "yaml"))
        .collect();
    entries.sort();

    let teams = entries
        .iter()
        .map(|path| -> Result<TeamFile, GovernanceError> {
            let content = std::fs::read_to_string(path).map_err(|e| GovernanceError::ReadFile {
                path: path.clone(),
                source: e,
            })?;
            serde_saphyr::from_str(&content).map_err(|e| GovernanceError::ParseYaml {
                path: path.clone(),
                source: e,
            })
        })
        .collect::<Result<Vec<_>, _>>()?;

    if teams.is_empty() {
        return Err(GovernanceError::NoTeamFiles(teams_dir));
    }

    Ok(teams)
}

// Forgejo usernames are case-insensitive, lowercase them to keep terraform resource keys stable
fn normalize_usernames(tech: &mut TechConfig, teams: &mut [TeamFile]) {
    tech.tech_director = tech.tech_director.to_lowercase();
    for team in teams {
        lowercase(&mut team.team.leads);
        lowercase(&mut team.team.group.members);
        for project in &mut team.team.projects {
            lowercase(&mut project.group.members);
        }
    }
}

fn lowercase(users: &mut BTreeSet<String>) {
    *users = std::mem::take(users)
        .into_iter()
        .map(|u| u.to_lowercase())
        .collect();
}
