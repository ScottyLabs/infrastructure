use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechFile {
    pub tech: TechConfig,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechConfig {
    pub communication: CommunicationConfig,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct CommunicationConfig {
    /// Org-wide channels that are not owned by a team (e.g. open-source, merch, finance)
    #[serde(default)]
    pub channels: Vec<TechChannel>,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechChannel {
    pub name: String,
    pub slug: String,
    pub discord: Option<String>,
    pub slack: Option<String>,
    /// Group in groups.yaml to add to the channel
    pub members: Option<String>,
}
