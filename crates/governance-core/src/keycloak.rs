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

    /// Linked accounts of the CMU user with the given Andrew ID, keyed by identity provider
    pub fn lookup_identity_links(
        &self,
        andrew_id: &str,
    ) -> Result<HashMap<String, String>, String> {
        let users_url = format!(
            "{}/admin/realms/{}/users?username={andrew_id}&exact=true",
            self.url, self.realm
        );
        let mut resp = ureq::get(&users_url)
            .header("Authorization", &format!("Bearer {}", self.token))
            .call()
            .map_err(|e| format!("user lookup for {andrew_id}: {e}"))?;

        let users: Vec<serde_json::Value> = resp
            .body_mut()
            .read_json()
            .map_err(|e| format!("parse error: {e}"))?;

        let user = users
            .first()
            .ok_or_else(|| format!("no keycloak user found for andrew id {andrew_id}"))?;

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
            .map_err(|e| format!("identity links for {andrew_id}: {e}"))?;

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
