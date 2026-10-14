use std::collections::HashMap;

/// Identity key holding the Andrew ID, which is the username of the LDAP-backed Keycloak user
pub const ANDREW_ID: &str = "andrew_id";

pub struct KeycloakClient {
    url: String,
    realm: String,
    token: String,
}

impl KeycloakClient {
    pub fn connect(
        url: &str,
        realm: &str,
        client_id: &str,
        client_secret: &str,
    ) -> Result<Self, String> {
        let token_url = format!("{url}/realms/{realm}/protocol/openid-connect/token");
        let mut resp = ureq::post(&token_url)
            .send_form([
                ("grant_type", "client_credentials"),
                ("client_id", client_id),
                ("client_secret", client_secret),
            ])
            .map_err(|e| format!("token request failed: {e}"))?;

        let body: serde_json::Value = resp
            .body_mut()
            .read_json()
            .map_err(|e| format!("failed to parse token response: {e}"))?;

        let token = body["access_token"]
            .as_str()
            .ok_or_else(|| "no access_token in response".to_string())?
            .to_string();

        Ok(Self {
            url: url.to_string(),
            realm: realm.to_string(),
            token,
        })
    }

    pub fn lookup_identity_links(
        &self,
        forgejo_user: &str,
        forgejo_url: &str,
        forgejo_token: Option<&str>,
    ) -> Result<HashMap<String, String>, String> {
        let forgejo_id = resolve_forgejo_user_id(forgejo_url, forgejo_user, forgejo_token)?;
        let users_url = format!(
            "{}/admin/realms/{}/users?idpAlias=cmu-dev&idpUserId={forgejo_id}",
            self.url, self.realm
        );
        let mut resp = ureq::get(&users_url)
            .header("Authorization", &format!("Bearer {}", self.token))
            .call()
            .map_err(|e| format!("user lookup for {forgejo_user}: {e}"))?;

        let users: Vec<serde_json::Value> = resp
            .body_mut()
            .read_json()
            .map_err(|e| format!("parse error: {e}"))?;

        let user = users
            .first()
            .ok_or_else(|| format!("no keycloak user found for forgejo user {forgejo_user}"))?;

        let user_id = user["id"]
            .as_str()
            .ok_or_else(|| "user has no id".to_string())?;

        let links_url = format!(
            "{}/admin/realms/{}/users/{user_id}/federated-identity",
            self.url, self.realm
        );
        let mut links_resp = ureq::get(&links_url)
            .header("Authorization", &format!("Bearer {}", self.token))
            .call()
            .map_err(|e| format!("identity links for {forgejo_user}: {e}"))?;

        let links: Vec<serde_json::Value> = links_resp
            .body_mut()
            .read_json()
            .map_err(|e| format!("parse error: {e}"))?;

        let mut result: HashMap<String, String> = HashMap::new();
        for l in &links {
            if let (Some(provider), Some(username)) =
                (l["identityProvider"].as_str(), l["userName"].as_str())
            {
                result.insert(provider.to_string(), username.to_string());
                if let Some(user_id_val) = l["userId"].as_str() {
                    result.insert(format!("{provider}_id"), user_id_val.to_string());
                }
            }
        }

        if user["federationLink"].is_string()
            && let Some(andrew_id) = user["username"].as_str()
        {
            result.insert(ANDREW_ID.to_string(), andrew_id.to_string());
        }

        if let Some(apple_email) = user["attributes"]["apple_email"][0].as_str() {
            result.insert("apple_email".to_string(), apple_email.to_string());
        }
        for (field, key) in [("firstName", "first_name"), ("lastName", "last_name")] {
            if let Some(name) = user[field].as_str() {
                result.insert(key.to_string(), name.to_string());
            }
        }

        result.insert("keycloak_user_id".to_string(), user_id.to_string());

        Ok(result)
    }
}

fn resolve_forgejo_user_id(
    forgejo_url: &str,
    username: &str,
    forgejo_token: Option<&str>,
) -> Result<String, String> {
    let api_url = format!("{forgejo_url}/api/v1/users/{username}");
    let mut resp = match ureq::get(&api_url).call() {
        Ok(r) => r,
        Err(ureq::Error::StatusCode(404)) => {
            if let Some(tok) = forgejo_token {
                ureq::get(&api_url)
                    .header("Authorization", &format!("token {tok}"))
                    .call()
                    .map_err(|e| format!("forgejo user lookup for {username}: {e}"))?
            } else {
                return Err(format!(
                    "forgejo user lookup for {username}: http status: 404"
                ));
            }
        }
        Err(e) => return Err(format!("forgejo user lookup for {username}: {e}")),
    };

    let body: serde_json::Value = resp
        .body_mut()
        .read_json()
        .map_err(|e| format!("parse error: {e}"))?;

    body["id"]
        .as_i64()
        .map(|id| id.to_string())
        .ok_or_else(|| format!("forgejo user {username} has no id"))
}
