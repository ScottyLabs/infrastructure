use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread;

use serde::de::DeserializeOwned;
use serde_json::Value;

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

    /// Every user linked to the identity provider
    pub fn linked_users(&self, alias: &str) -> Result<Vec<Value>, String> {
        // Fastest page size and request count measured against Keycloak
        const PAGE: usize = 100;
        const WORKERS: usize = 32;

        let count: usize = self.get(&format!("users/count?idpAlias={alias}"))?;
        let next = AtomicUsize::new(0);

        thread::scope(|s| {
            let workers: Vec<_> = (0..WORKERS.min(count.div_ceil(PAGE)))
                .map(|_| {
                    s.spawn(|| -> Result<Vec<Value>, String> {
                        let mut users = Vec::new();
                        loop {
                            let first = next.fetch_add(PAGE, Ordering::Relaxed);
                            if first >= count {
                                return Ok(users);
                            }

                            let path = format!("users?idpAlias={alias}&first={first}&max={PAGE}");
                            users.extend(self.get::<Vec<Value>>(&path)?);
                        }
                    })
                })
                .collect();

            let mut users = Vec::with_capacity(count);
            for worker in workers {
                users.extend(worker.join().expect("user listing panicked")?);
            }

            Ok(users)
        })
    }

    fn get<T: DeserializeOwned>(&self, path: &str) -> Result<T, String> {
        let url = format!("{}/admin/realms/{}/{path}", self.url, self.realm);
        ureq::get(&url)
            .header("Authorization", &format!("Bearer {}", self.token))
            .call()
            .and_then(|mut response| response.body_mut().read_json())
            .map_err(|e| format!("{path}: {e}"))
    }
}
