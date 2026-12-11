use std::collections::HashMap;
use std::thread;

use serde::Serialize;
use serde_json::Value;

use crate::keycloak::KeycloakClient;
use crate::org::services;

/// Accounts linked to a CMU user's Keycloak account
#[derive(Debug, Default, Serialize)]
pub struct Identity {
    /// Forgejo login
    #[serde(rename = "cmu-dev", skip_serializing_if = "Option::is_none")]
    pub cmu_dev: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub discord_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub slack_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub apple_email: Option<String>,
    pub first_name: String,
    pub last_name: String,
}

impl Identity {
    fn new(user: &Value) -> Self {
        Self {
            apple_email: attribute(user, "apple_email"),
            first_name: user["firstName"].as_str().unwrap_or_default().to_string(),
            last_name: user["lastName"].as_str().unwrap_or_default().to_string(),
            ..Self::default()
        }
    }
}

/// Identities of every user linked to cmu-dev, Discord, or Slack, by Andrew ID
pub fn resolve(kc: &KeycloakClient) -> Result<HashMap<String, Identity>, String> {
    let (logins, cmu_dev, discord, slack) = thread::scope(|s| {
        let logins = s.spawn(forgejo_logins);
        let cmu_dev = s.spawn(|| kc.linked_users("cmu-dev"));
        let discord = s.spawn(|| kc.linked_users("discord"));
        let slack = s.spawn(|| kc.linked_users("slack"));
        let join = "identity lookup panicked";
        (
            logins.join().expect(join),
            cmu_dev.join().expect(join),
            discord.join().expect(join),
            slack.join().expect(join),
        )
    });
    let logins = logins?;
    let mut identities = HashMap::new();

    // Forgejo logins change on rename
    for user in cmu_dev? {
        let Some(id) = attribute(&user, "cmudev_id") else {
            continue;
        };

        let login = logins
            .get(&id)
            .ok_or_else(|| format!("no forgejo user has id {id}"))?;
        entry(&mut identities, &user).cmu_dev = Some(login.clone());
    }

    for user in discord? {
        entry(&mut identities, &user).discord_id = attribute(&user, "discord_id");
    }

    for user in slack? {
        entry(&mut identities, &user).slack_id = attribute(&user, "slack_id");
    }

    Ok(identities)
}

fn entry<'a>(identities: &'a mut HashMap<String, Identity>, user: &Value) -> &'a mut Identity {
    let username = user["username"].as_str().unwrap_or_default();
    identities
        .entry(username.to_string())
        .or_insert_with(|| Identity::new(user))
}

fn attribute(user: &Value, name: &str) -> Option<String> {
    user["attributes"][name][0].as_str().map(String::from)
}

/// Every Forgejo user's login, by user ID
fn forgejo_logins() -> Result<HashMap<String, String>, String> {
    let mut logins = HashMap::new();

    for page in 1.. {
        let url = format!(
            "{}/api/v1/users/search?limit=50&page={page}",
            services::FORGEJO.base_url
        );
        let body: Value = ureq::get(&url)
            .call()
            .and_then(|mut response| response.body_mut().read_json())
            .map_err(|e| format!("forgejo user search: {e}"))?;
        let users = body["data"]
            .as_array()
            .ok_or("forgejo user search returned no data")?;
        if users.is_empty() {
            break;
        }

        for user in users {
            if let (Some(id), Some(login)) = (user["id"].as_i64(), user["login"].as_str()) {
                logins.insert(id.to_string(), login.to_string());
            }
        }
    }

    Ok(logins)
}
