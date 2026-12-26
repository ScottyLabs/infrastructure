use governance_core::loader::GovernanceData;
use governance_schema::team::GoogleGroupKind;
use serde_json::{Value, json};

use crate::tf_json::TfJsonFile;

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    let synced = data
        .groups
        .iter()
        .map(|(name, group)| (governance_core::org::cmu::address(name), group.kind));
    let projects = data
        .teams
        .iter()
        .flat_map(|t| &t.team.projects)
        .flat_map(|p| &p.google_groups)
        .map(|g| (g.email.clone(), g.kind));

    for (email, kind) in synced.chain(projects) {
        let local = email.split('@').next().unwrap_or_default();
        tf.add_resource(
            "googlegroups_settings",
            &local.replace(['-', '.'], "_"),
            settings(&email, local, kind),
        );
    }

    tf
}

fn settings(email: &str, local: &str, kind: GoogleGroupKind) -> Value {
    let (posters, moderators, group_type, default_sender, reply_to) = match kind {
        GoogleGroupKind::Contact => (
            "anyone",
            "members",
            "collaborative_inbox",
            "group",
            "author",
        ),
        GoogleGroupKind::Discussion => ("members", "managers", "discussion", "author", "group"),
        GoogleGroupKind::Announce => ("managers", "managers", "discussion", "group", "author"),
    };

    json!({
        "group": email,
        "group_type": group_type,
        "who_can_see_group": "organization",
        "who_can_join": "invited_only",
        "who_can_modify_group_details": "owners",
        "who_can_view_conversations": "members",
        "who_can_post": posters,
        "who_can_view_members": "members",
        "who_can_modify_custom_roles": "owners",
        "who_can_contact_owners": "members",
        "who_can_view_member_emails": "members",
        "who_can_reply_privately": "members",
        "who_can_attach_files": posters,
        "who_can_moderate_content": moderators,
        "who_can_moderate_metadata": moderators,
        "who_can_post_as_group": moderators,
        "allow_email_posting": true,
        "allow_web_posting": true,
        "conversation_history": true,
        "conversation_mode": true,
        "default_sender": default_sender,
        "subject_prefix": format!("[{local}]"),
        "reply_to": reply_to,
    })
}
