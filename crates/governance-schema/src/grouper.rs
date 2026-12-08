use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

/// Google Group name to the Grouper group it's synced from
pub type GrouperFile = BTreeMap<String, SyncedGroup>;

/// Source and aliases of a Google Group
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(untagged)]
pub enum SyncedGroup {
    Grouper(Source),
    Aliased(AliasedGroup),
}

/// A synced Google Group that receives mail
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct AliasedGroup {
    pub includes: Source,
    /// Forwarded addresses, with *@scottylabs.org as the catch-all
    pub aliases: Vec<String>,
}

/// A Grouper group, or groups to nest in a new access:<name> group
#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(untagged)]
pub enum Source {
    Group(String),
    Nested(Vec<String>),
}

impl SyncedGroup {
    pub fn includes(&self) -> &Source {
        match self {
            Self::Grouper(source) => source,
            Self::Aliased(group) => &group.includes,
        }
    }

    pub fn aliases(&self) -> &[String] {
        match self {
            Self::Grouper(_) => &[],
            Self::Aliased(group) => &group.aliases,
        }
    }
}
