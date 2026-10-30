use std::collections::BTreeMap;

use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct GrouperFile {
    /// Google Group name to the Grouper group it's synced from
    pub google_groups: BTreeMap<String, String>,
}
