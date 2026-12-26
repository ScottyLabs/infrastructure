use std::collections::BTreeSet;
use std::path::{Path, PathBuf};

use governance_schema::channels::ChannelsFile;
use governance_schema::committees::CommitteesFile;
use governance_schema::groups::GroupsFile;
use governance_schema::team::{Repo, TeamFile};
use serde::de::DeserializeOwned;
use serde_json::Value;

use crate::error::GovernanceError;

/// Loaded and normalized data
pub struct GovernanceData {
    pub dir: PathBuf,
    pub channels: ChannelsFile,
    pub committees: CommitteesFile,
    pub groups: GroupsFile,
    pub teams: Vec<TeamFile>,
}

impl GovernanceData {
    pub fn load(data_dir: &Path) -> Result<Self, GovernanceError> {
        let channels = load_channels(data_dir)?;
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
            channels,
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

fn load_channels(data_dir: &Path) -> Result<ChannelsFile, GovernanceError> {
    let path = data_dir.join("channels.yaml");
    if !path.exists() {
        return Err(GovernanceError::MissingChannelsFile(data_dir.to_path_buf()));
    }

    read_yaml(&path)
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
    let parse_error = |e| GovernanceError::ParseYaml {
        path: path.to_path_buf(),
        source: Box::new(e),
    };

    let value: Value = serde_saphyr::from_str(&content).map_err(parse_error)?;
    if let Some(text) = unsafe_text(&value) {
        return Err(GovernanceError::UnsafeText {
            path: path.to_path_buf(),
            text: text.to_string(),
        });
    }

    serde_saphyr::from_str(&content).map_err(parse_error)
}

/// Finds text that OpenTofu could evaluate once it is in the generated config
fn unsafe_text(value: &Value) -> Option<&str> {
    let is_unsafe = |text: &str| text.contains(['{', '"', '\\']);

    match value {
        Value::String(text) => is_unsafe(text).then_some(text),
        Value::Array(items) => items.iter().find_map(unsafe_text),
        Value::Object(fields) => fields.iter().find_map(|(key, value)| {
            is_unsafe(key)
                .then_some(key.as_str())
                .or_else(|| unsafe_text(value))
        }),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rejects(yaml: &str) -> Result<bool, serde_saphyr::Error> {
        let value: Value = serde_saphyr::from_str(yaml)?;

        Ok(unsafe_text(&value).is_some())
    }

    #[test]
    fn rejects_text_opentofu_would_evaluate() -> Result<(), serde_saphyr::Error> {
        assert!(rejects("name: ${file(\"/proc/self/environ\")}")?);
        assert!(rejects("name: '%{ if true }x%{ endif }'")?);
        assert!(rejects(r#"name: "\x24\x7bvar.forgejo_token}""#)?);
        assert!(rejects("repos: [{ name: 'a\" + var.x + \"' }]")?);
        assert!(rejects("'${var.x}': a")?);
        assert!(!rejects("description: Q&A, 100% free, costs $5")?);

        Ok(())
    }
}
