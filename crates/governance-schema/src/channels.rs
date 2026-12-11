use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

pub type ChannelsFile = Vec<OrgChannel>;

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct OrgChannel {
    pub name: String,
    pub slug: String,
    pub discord: Option<String>,
    pub slack: Option<String>,
    /// Group in groups.yaml to add to the channel
    pub members: Option<String>,
}
