use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

use crate::team::GoogleGroupKind;

/// Google Group name to the Grouper group it's synced from
pub type GroupsFile = BTreeMap<String, SyncedGroup>;

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct SyncedGroup {
    /// Several groups are nested in a new access:<name> group
    pub members: Source,
    /// Groups added as managers beside access:sl-admin
    pub managers: Option<Source>,
    pub kind: GoogleGroupKind,
    /// Forwarded addresses, with *@scottylabs.org as the catch-all
    #[serde(default)]
    pub aliases: Vec<String>,
    /// Discord role given to the group's members
    pub discord_role: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(untagged)]
pub enum Source {
    Group(String),
    Nested(Vec<String>),
}

impl Source {
    pub fn paths(&self) -> &[String] {
        match self {
            Self::Group(path) => std::slice::from_ref(path),
            Self::Nested(paths) => paths,
        }
    }
}
