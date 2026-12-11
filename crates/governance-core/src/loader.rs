use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use governance_schema::committees::CommitteesFile;
use governance_schema::groups::GroupsFile;
use governance_schema::team::{Repo, TeamFile};
use governance_schema::tech::{TechConfig, TechFile};
use serde::de::DeserializeOwned;

use crate::error::GovernanceError;

/// Loaded and normalized data
pub struct GovernanceData {
    pub dir: PathBuf,
    pub tech: TechConfig,
    pub committees: CommitteesFile,
    pub groups: GroupsFile,
    pub teams: Vec<TeamFile>,
}

impl GovernanceData {
    pub fn load(data_dir: &Path) -> Result<Self, GovernanceError> {
        let tech = load_tech(data_dir)?;
        let mut committees = load_committees(data_dir)?;
        let groups = load_groups(data_dir)?;
        let mut teams = load_teams(data_dir)?;
        normalize_andrew_ids(&mut committees, &mut teams);

        let tech_director = &committees.committees.tech.director;
        for team in &mut teams {
            team.team.leads.insert(tech_director.clone());
        }

        Ok(Self {
            dir: data_dir.to_path_buf(),
            tech,
            committees,
            groups,
            teams,
        })
    }

    pub fn tech_director(&self) -> &str {
        &self.committees.committees.tech.director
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
        self.teams
            .iter()
            .flat_map(|team| team.team.secret_namespaces())
    }

    pub fn secret_namespace_of(&self, repo: &str) -> Option<&str> {
        governance_schema::team::secret_namespace_of(&self.teams, repo)
    }
}

fn load_tech(data_dir: &Path) -> Result<TechConfig, GovernanceError> {
    let path = data_dir.join("tech.yaml");
    if !path.exists() {
        return Err(GovernanceError::MissingTechFile(data_dir.to_path_buf()));
    }
    read_yaml::<TechFile>(&path).map(|file| file.tech)
}

fn load_committees(data_dir: &Path) -> Result<CommitteesFile, GovernanceError> {
    let path = data_dir.join("committees.yaml");
    if !path.exists() {
        return Err(GovernanceError::MissingCommitteesFile(
            data_dir.to_path_buf(),
        ));
    }
    read_yaml(&path)
}

fn load_groups(data_dir: &Path) -> Result<GroupsFile, GovernanceError> {
    let path = data_dir.join("groups.yaml");
    if !path.exists() {
        return Err(GovernanceError::MissingGroupsFile(data_dir.to_path_buf()));
    }
    read_yaml(&path)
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
        .into_iter()
        .map(|path| {
            let team: TeamFile = read_yaml(&path)?;
            Ok(TeamFile { path, ..team })
        })
        .collect::<Result<Vec<_>, GovernanceError>>()?;

    if teams.is_empty() {
        return Err(GovernanceError::NoTeamFiles(teams_dir));
    }

    Ok(teams)
}

// Andrew IDs are case-insensitive, lowercase them to keep terraform resource keys stable
fn normalize_andrew_ids(committees: &mut CommitteesFile, teams: &mut [TeamFile]) {
    committees.director = committees.director.to_lowercase();

    let tech = &mut committees.committees.tech;
    tech.director = tech.director.to_lowercase();

    for committee in committees.committees.other.values_mut() {
        committee.director = committee.director.to_lowercase();
        let team_roles = committee
            .teams
            .values_mut()
            .flat_map(|t| t.roles.values_mut());

        for role in committee.roles.values_mut().chain(team_roles) {
            lowercase(&mut role.members);
        }
    }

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

fn read_yaml<T: DeserializeOwned>(path: &Path) -> Result<T, GovernanceError> {
    let content = std::fs::read_to_string(path).map_err(|e| GovernanceError::ReadFile {
        path: path.to_path_buf(),
        source: e,
    })?;
    serde_saphyr::from_str(&content).map_err(|e| GovernanceError::ParseYaml {
        path: path.to_path_buf(),
        source: Box::new(e),
    })
}
