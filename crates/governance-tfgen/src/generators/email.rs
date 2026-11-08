use std::collections::BTreeMap;

use governance_core::loader::GovernanceData;
use serde_json::json;

use super::add_secret;
use crate::tf_json::TfJsonFile;

struct Sender<'a> {
    key: String,
    repo: &'a str,
    from: &'a str,
    domain: &'a str,
    inbox: &'a str,
}

pub fn generate(data: &GovernanceData) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    let senders: Vec<Sender> = data
        .teams
        .iter()
        .flat_map(|team| {
            team.team.projects.iter().flat_map(move |project| {
                project.group.repos.iter().filter_map(move |repo| {
                    let email = repo.features.email.as_ref()?;
                    Some(Sender {
                        key: format!("{}_{}", team.team.group.slug, repo.name.replace('-', "_")),
                        repo: &repo.name,
                        from: &email.from,
                        domain: email.from.split_once('@')?.1,
                        inbox: &email.inbox,
                    })
                })
            })
        })
        .collect();
    if senders.is_empty() {
        return tf;
    }

    let zone = |domain: &str| domain.replace(['.', '-'], "_");
    let account = |domain: &str| format!("data.cloudflare_zone.{}.account.id", zone(domain));

    tf.add_data(
        "cloudflare_api_token_permission_groups_list",
        "email_sending",
        json!({ "name": "Email Sending Write" }),
    );

    let domains: BTreeMap<&str, ()> = senders.iter().map(|s| (s.domain, ())).collect();
    for domain in domains.keys() {
        let key = zone(domain);
        tf.add_data(
            "cloudflare_zone",
            &key,
            json!({ "filter": { "name": domain } }),
        );
        tf.add_resource(
            "cloudflare_email_sending_subdomain",
            &key,
            json!({
                "zone_id": format!("${{data.cloudflare_zone.{key}.id}}"),
                "name": domain,
            }),
        );
        tf.add_resource(
            "cloudflare_email_routing_dns",
            &key,
            json!({ "zone_id": format!("${{data.cloudflare_zone.{key}.id}}") }),
        );
    }

    let inboxes: BTreeMap<&str, &str> = senders.iter().map(|s| (s.inbox, s.domain)).collect();
    for (inbox, domain) in &inboxes {
        tf.add_resource(
            "cloudflare_email_routing_address",
            &inbox_key(inbox),
            json!({
                "account_id": format!("${{{}}}", account(domain)),
                "email": inbox,
            }),
        );
    }

    for sender in &senders {
        let zone_key = zone(sender.domain);
        let key = &sender.key;

        tf.add_resource(
            "cloudflare_email_routing_rule",
            key,
            json!({
                "zone_id": format!("${{data.cloudflare_zone.{zone_key}.id}}"),
                "name": sender.from,
                "enabled": true,
                "matchers": [{ "type": "literal", "field": "to", "value": sender.from }],
                "actions": [{
                    "type": "forward",
                    "value": [format!("${{cloudflare_email_routing_address.{}.email}}", inbox_key(sender.inbox))],
                }],
            }),
        );

        tf.add_resource(
            "cloudflare_api_token",
            key,
            json!({
                "name": format!("email-{}", sender.repo),
                "policies": [{
                    "effect": "allow",
                    "permission_groups": [{
                        "id": "${one(data.cloudflare_api_token_permission_groups_list.email_sending.result).id}",
                    }],
                    "resources": format!(
                        "${{jsonencode({{ \"com.cloudflare.api.account.${{{}}}\" = \"*\" }})}}",
                        account(sender.domain)
                    ),
                }],
            }),
        );

        let secrets = [
            ("EMAIL_FROM", format!("{:?}", sender.from)),
            ("EMAIL_INBOX", format!("{:?}", sender.inbox)),
            ("SMTP_HOST", "\"smtp.mx.cloudflare.net\"".to_string()),
            ("SMTP_PORT", "\"465\"".to_string()),
            ("SMTP_USERNAME", "\"api_token\"".to_string()),
            ("SMTP_PASSWORD", format!("cloudflare_api_token.{key}.value")),
        ];
        for (var, value) in &secrets {
            let secret_key = format!("{key}_prod_{}", var.to_lowercase());
            add_secret(&mut tf, &secret_key, sender.repo, "prod", var, value);
        }
    }

    tf
}

fn inbox_key(inbox: &str) -> String {
    inbox
        .split('@')
        .next()
        .unwrap_or_default()
        .replace(['-', '.'], "_")
}
