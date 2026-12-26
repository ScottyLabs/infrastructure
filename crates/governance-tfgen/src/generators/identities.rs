use serde_json::json;

use crate::tf_json::TfJsonFile;

pub fn generate_identity_locals() -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    // Written by the Atlantis hook
    tf.add_local(
        "identities",
        json!("${jsondecode(file(\"../../identities.json\"))}"),
    );

    tf
}

pub fn identity_link(user_key: &str, field: &str) -> String {
    format!("${{local.identities[\"{user_key}\"][\"{field}\"]}}")
}
