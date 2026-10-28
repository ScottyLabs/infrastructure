use std::collections::{BTreeMap, BTreeSet};

use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct CommitteesFile {
    /// Director of ScottyLabs
    pub director: String,
    pub committees: Committees,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct Committees {
    /// Roles and teams from governance teams
    pub tech: TechCommittee,
    #[serde(flatten)]
    pub other: BTreeMap<String, Committee>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct TechCommittee {
    pub name: String,
    pub director: String,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Committee {
    pub name: String,
    pub director: String,
    /// Roles in no team, such as head-of-logistics
    #[serde(default)]
    pub roles: BTreeMap<String, Role>,
    #[serde(default)]
    pub teams: BTreeMap<String, CommitteeTeam>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct CommitteeTeam {
    pub name: String,
    /// Roles in the team, such as head-of-marketing
    #[serde(default)]
    pub roles: BTreeMap<String, Role>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Role {
    pub name: String,
    #[serde(default)]
    pub members: BTreeSet<String>,
}
