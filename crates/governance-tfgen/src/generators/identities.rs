use governance_core::loader::GovernanceData;
use serde_json::json;

use crate::tf_json::TfJsonFile;

pub fn generate_identity_data_sources(_data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    tf.add_data(
        "external",
        "identities",
        json!({
            "program": ["governance", "--data-dir", "../../data", "resolve-identities"],
        }),
    );

    tf
}

pub fn identity_link(user_key: &str, field: &str) -> String {
    format!("${{jsondecode(data.external.identities.result[\"{user_key}\"])[\"{field}\"]}}")
}
