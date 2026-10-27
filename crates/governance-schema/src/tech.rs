use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechFile {
    pub tech: TechConfig,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct TechConfig {
    pub name: String,
    pub tech_director: String,
    pub forgejo: Option<ForgejoConfig>,
    pub github: Option<GithubConfig>,
    pub communication: Option<CommunicationConfig>,
    pub keycloak: Option<KeycloakConnection>,
    pub google_groups: Option<GoogleGroupsConnection>,
    pub google_play: Option<GooglePlayConnection>,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct ForgejoConfig {
    pub org: String,
    pub url: String,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct GithubConfig {
    pub org: String,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct CommunicationConfig {
    pub discord_guild_id: String,
    pub discord_hub_channel_id: String,
    pub discord_leads_channel_id: String,
    pub slack_workspace: String,
    pub slack_team_id: String,
    pub slack_hub_channel_id: String,
    pub slack_leads_channel_id: String,
    pub matrix_domain: String,
    pub matrix_homeserver_url: String,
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

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct KeycloakConnection {
    pub url: String,
    pub realm: String,
    pub redirect_uri: String,
    pub dev_redirect_uri: String,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct GoogleGroupsConnection {
    pub admin: String,
    pub ops: String,
    pub tech: String,
}

#[derive(Debug, Clone, Deserialize, Serialize, JsonSchema)]
pub struct GooglePlayConnection {
    pub developer_id: String,
}
