use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechFile {
    pub tech: TechConfig,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechConfig {
    pub communication: Option<CommunicationConfig>,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct CommunicationConfig {
    pub discord_hub_channel_id: String,
    pub discord_leads_channel_id: String,
    pub slack_hub_channel_id: String,
    pub slack_leads_channel_id: String,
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
}
