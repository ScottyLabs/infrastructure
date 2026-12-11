use std::collections::{BTreeMap, HashMap, HashSet};

use crate::loader::GovernanceData;
use crate::org::cmu;
use crate::org::services::POSTHOG;

// PostHog organization membership levels
pub const LEVEL_MEMBER: i64 = 1;
pub const LEVEL_OWNER: i64 = 15;

// devops are owners (true), posthog-project leads are members (false), existing owner excluded
pub fn invite_roster(data: &GovernanceData) -> BTreeMap<String, bool> {
    let mut roster: BTreeMap<String, bool> = BTreeMap::new();

    for team in &data.teams {
        let t = &team.team;

        if t.group.slug == "devops" {
            for user in t.everyone() {
                roster.insert(user.to_string(), true);
            }

            continue;
        }

        if t.repos().any(|r| r.features.posthog.is_some()) {
            for lead in &t.leads {
                roster.entry(lead.clone()).or_insert(false);
            }
        }
    }

    roster.remove(data.tech_director());
    roster
}

// Invite anyone on the roster who isn't in the PostHog organization yet
pub fn reconcile_invites(data: &GovernanceData, dry_run: bool) -> Result<(), String> {
    let roster = invite_roster(data);
    if roster.is_empty() {
        eprintln!("posthog invite roster is empty");
        return Ok(());
    }

    let client = PosthogClient::from_env()?;
    let members = client.member_levels()?;
    let pending = client.pending_invite_emails()?;

    let mut sent = 0;
    for (andrew_id, is_owner) in &roster {
        let level = if *is_owner { LEVEL_OWNER } else { LEVEL_MEMBER };
        let email = cmu::address(andrew_id);
        let key = email.to_lowercase();

        if let Some(current) = members.get(&key) {
            if *current < level {
                eprintln!(
                    "note: {email} is a member at level {current} but should be {level}, promote manually"
                );
            }

            continue;
        }

        if pending.contains(&key) {
            continue;
        }

        if dry_run {
            eprintln!("would invite {email} at level {level}");
        } else {
            client.create_invite(&email, level)?;
            eprintln!("invited {email} at level {level}");
            sent += 1;
        }
    }

    eprintln!("posthog invite reconcile complete, {sent} sent");
    Ok(())
}

// PostHog organization API client for invite reconciliation
pub struct PosthogClient {
    token: String,
}

impl PosthogClient {
    // Build from env, error when creds are absent
    pub fn from_env() -> Result<Self, String> {
        let token = env_nonempty("POSTHOG_TOKEN").ok_or("POSTHOG_TOKEN not set")?;
        Ok(Self { token })
    }

    // Collect every page of an org subresource, following the cursor
    fn paginate(&self, resource: &str) -> Result<Vec<serde_json::Value>, String> {
        let mut out = Vec::new();
        let mut url = format!(
            "{}/api/organizations/{}/{resource}/?limit=200",
            POSTHOG.base_url, POSTHOG.account
        );

        loop {
            let mut resp = ureq::get(&url)
                .header("Authorization", &format!("Bearer {}", self.token))
                .call()
                .map_err(|e| format!("get {resource}: {e}"))?;
            let body: serde_json::Value = resp
                .body_mut()
                .read_json()
                .map_err(|e| format!("parse {resource}: {e}"))?;

            if let Some(results) = body["results"].as_array() {
                out.extend(results.iter().cloned());
            }

            match body["next"].as_str() {
                Some(next) if !next.is_empty() => url = next.to_string(),
                _ => break,
            }
        }

        Ok(out)
    }

    // Map each member email lowercased to their org level
    pub fn member_levels(&self) -> Result<HashMap<String, i64>, String> {
        let mut levels = HashMap::new();
        for member in self.paginate("members")? {
            if let Some(email) = member["user"]["email"].as_str() {
                let level = member["level"].as_i64().unwrap_or(LEVEL_MEMBER);
                levels.insert(email.to_lowercase(), level);
            }
        }

        Ok(levels)
    }

    // Lowercased target emails of invites awaiting acceptance
    pub fn pending_invite_emails(&self) -> Result<HashSet<String>, String> {
        let mut emails = HashSet::new();
        for invite in self.paginate("invites")? {
            // Expired invites no longer count as pending, let them be re-sent
            if invite["is_expired"].as_bool() == Some(true) {
                continue;
            }

            if let Some(email) = invite["target_email"].as_str() {
                emails.insert(email.to_lowercase());
            }
        }

        Ok(emails)
    }

    // Send an invite at the given level
    pub fn create_invite(&self, email: &str, level: i64) -> Result<(), String> {
        ureq::post(&format!(
            "{}/api/organizations/{}/invites/",
            POSTHOG.base_url, POSTHOG.account
        ))
        .header("Authorization", &format!("Bearer {}", self.token))
        .send_json(serde_json::json!({ "target_email": email, "level": level }))
        .map_err(|e| format!("invite {email}: {e}"))?;
        Ok(())
    }
}

// Env var read that treats empty as absent
fn env_nonempty(key: &str) -> Option<String> {
    std::env::var(key).ok().filter(|v| !v.is_empty())
}
