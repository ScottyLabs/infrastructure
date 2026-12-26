use serde_json::json;

use crate::org::services::SLACK;

pub fn invite(channel: &str, user: &str) -> Result<(), String> {
    let token = token()?;

    // Best-effort self-join so a freshly authed relay user can invite others
    if let Err(e) = post(&token, "conversations.join", &json!({ "channel": channel })) {
        eprintln!("{e}");
    }

    let body = post(
        &token,
        "conversations.invite",
        &json!({ "channel": channel, "users": user }),
    )?;
    check(&body, "invite", channel, &["already_in_channel"])
}

pub fn kick(channel: &str, user: &str) -> Result<(), String> {
    let token = token()?;
    let body = post(
        &token,
        "conversations.kick",
        &json!({ "channel": channel, "user": user }),
    )?;
    check(&body, "kick", channel, &["not_in_channel"])
}

fn token() -> Result<String, String> {
    std::env::var("SLACK_TOKEN").map_err(|e| format!("SLACK_TOKEN: {e}"))
}

fn post(token: &str, method: &str, body: &serde_json::Value) -> Result<serde_json::Value, String> {
    ureq::post(&format!("{}/{method}", SLACK.base_url))
        .header("Authorization", &format!("Bearer {token}"))
        .send_json(body)
        .map_err(|e| format!("slack {method} request failed: {e}"))?
        .body_mut()
        .read_json()
        .map_err(|e| format!("slack {method} response read failed: {e}"))
}

fn check(
    body: &serde_json::Value,
    label: &str,
    channel: &str,
    tolerate: &[&str],
) -> Result<(), String> {
    if body["ok"].as_bool() == Some(true) {
        return Ok(());
    }

    let err = body["error"].as_str().unwrap_or("unknown");
    if tolerate.contains(&err) {
        return Ok(());
    }

    Err(format!("slack {label} {channel}: {err}"))
}
