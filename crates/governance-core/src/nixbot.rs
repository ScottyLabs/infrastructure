use std::thread;
use std::time::Duration;

use ureq::Agent;
use ureq::http::StatusCode;

// Retries outlast nixbot's 60s refresh cooldown
const ATTEMPTS: u32 = 12;
const RETRY_DELAY: Duration = Duration::from_secs(15);

/// Enables a Forgejo repo in nixbot, refreshing until nixbot has discovered it
pub fn enable(url: &str, repo: &str) -> Result<(), String> {
    let token = std::env::var("NIXBOT_TOKEN").map_err(|_| "NIXBOT_TOKEN not set".to_string())?;
    let auth = format!("Bearer {token}");
    let url = url.trim_end_matches('/');
    let agent: Agent = Agent::config_builder()
        .http_status_as_error(false)
        .max_redirects(0)
        .build()
        .into();

    for attempt in 1..=ATTEMPTS {
        let mut resp = agent
            .post(&format!("{url}/api/repos/gitea/{repo}/enable"))
            .header("Authorization", &auth)
            .send_empty()
            .map_err(|e| format!("nixbot enable {repo} request failed: {e}"))?;

        match resp.status() {
            status if status.is_success() => return Ok(()),
            StatusCode::NOT_FOUND => {}
            status => {
                let body = resp.body_mut().read_to_string().unwrap_or_default();
                return Err(format!("nixbot enable {repo}: {status}: {body}"));
            }
        }

        if attempt < ATTEMPTS {
            refresh(&agent, url, &auth)?;
            thread::sleep(RETRY_DELAY);
        }
    }

    Err(format!(
        "nixbot enable {repo}: still unknown to nixbot after {ATTEMPTS} attempts"
    ))
}

fn refresh(agent: &Agent, url: &str, auth: &str) -> Result<(), String> {
    let mut resp = agent
        .post(&format!("{url}/admin/repos/refresh"))
        .header("Authorization", auth)
        .send_form([("q", "")])
        .map_err(|e| format!("nixbot refresh request failed: {e}"))?;

    let status = resp.status();
    if status.is_client_error() || status.is_server_error() {
        let body = resp.body_mut().read_to_string().unwrap_or_default();
        return Err(format!("nixbot refresh: {status}: {body}"));
    }

    Ok(())
}
