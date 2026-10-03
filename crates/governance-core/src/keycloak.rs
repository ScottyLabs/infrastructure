use std::collections::HashMap;

pub const CMU_PROVIDER: &str = "cmu";

/// Former SAML provider
const CMU_PROVIDER_LEGACY: &str = "cmu-saml";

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

        // Some people are still on SAML, some are on entra
        if !result.contains_key(CMU_PROVIDER) {
            if let Some(andrew_id) = result.get(CMU_PROVIDER_LEGACY).cloned() {
                result.insert(CMU_PROVIDER.to_string(), andrew_id);
            }
            if let Some(nameid) = result.get(&format!("{CMU_PROVIDER_LEGACY}_id")).cloned() {
                result.insert(format!("{CMU_PROVIDER}_id"), nameid);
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
