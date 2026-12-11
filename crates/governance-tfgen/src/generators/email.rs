use std::collections::{BTreeMap, BTreeSet};

use governance_core::loader::GovernanceData;
use governance_core::org::{cmu, email};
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

/// An address forwarded to a Google Group synced from Grouper
struct Route<'a> {
    local: &'a str,
    domain: &'a str,
    address: &'a str,
    inbox: String,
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

    let routes: Vec<Route> = data
        .groups
        .iter()
        .flat_map(|(name, group)| {
            group.aliases.iter().filter_map(move |address| {
                let (local, domain) = address.split_once('@')?;
                Some(Route {
                    local,
                    domain,
                    address,
                    inbox: cmu::address(name),
                })
            })
        })
        .collect();
    if senders.is_empty() && routes.is_empty() {
        return tf;
    }

    let sending: BTreeSet<&str> = senders.iter().map(|s| s.domain).collect();
    let domains: BTreeSet<&str> = sending
        .iter()
        .copied()
        .chain(routes.iter().map(|r| r.domain))
        .collect();
    for domain in &domains {
        let key = zone(domain);
        let zone_id = format!("${{data.cloudflare_zone.{key}.id}}");
        tf.add_data(
            "cloudflare_zone",
            &key,
            json!({ "filter": { "name": domain } }),
        );
        if sending.contains(domain) {
            tf.add_resource(
                "cloudflare_email_sending_subdomain",
                &key,
                json!({ "zone_id": zone_id, "name": domain }),
            );
        }

        // Cloudflare refuses to turn on routing while another provider's MX record remains
        tf.add_data(
            "cloudflare_dns_records",
            &format!("{key}_mx"),
            json!({ "zone_id": zone_id, "type": "MX", "name": { "exact": domain } }),
        );
        tf.add_resource(
            "cloudflare_email_routing_dns",
            &key,
            json!({
                "count": format!(
                    "${{length([for r in data.cloudflare_dns_records.{key}_mx.result : r if !endswith(trimsuffix(r.content, \".\"), \"{mx}\")]) == 0 ? 1 : 0}}",
                    mx = email::CLOUDFLARE_MX_SUFFIX,
                ),
                "zone_id": zone_id,
            }),
        );
    }

    let inboxes: BTreeMap<&str, &str> = senders
        .iter()
        .map(|s| (s.inbox, s.domain))
        .chain(routes.iter().map(|r| (r.inbox.as_str(), r.domain)))
        .collect();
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

    let rules = senders
        .iter()
        .map(|s| (s.key.clone(), s.domain, s.from, s.inbox))
        .chain(routes.iter().filter(|r| r.local != "*").map(|r| {
            let key = format!(
                "{}_{}",
                zone(r.domain),
                r.local.replace(['.', '+', '-'], "_")
            );
            (key, r.domain, r.address, r.inbox.as_str())
        }));
    for (key, domain, address, inbox) in rules {
        tf.add_resource(
            "cloudflare_email_routing_rule",
            &key,
            json!({
                "zone_id": format!("${{data.cloudflare_zone.{}.id}}", zone(domain)),
                "name": address,
                "enabled": true,
                "matchers": [{ "type": "literal", "field": "to", "value": address }],
                "actions": [{ "type": "forward", "value": [forward_to(inbox)] }],
            }),
        );
    }

    for route in routes.iter().filter(|r| r.local == "*") {
        let key = zone(route.domain);
        tf.add_resource(
            "cloudflare_email_routing_catch_all",
            &key,
            json!({
                "zone_id": format!("${{data.cloudflare_zone.{key}.id}}"),
                "name": "catch-all",
                "enabled": true,
                "matchers": [{ "type": "all" }],
                "actions": [{ "type": "forward", "value": [forward_to(&route.inbox)] }],
            }),
        );
    }

    if senders.is_empty() {
        return tf;
    }

    tf.add_data(
        "cloudflare_api_token_permission_groups_list",
        "email_sending",
        json!({ "name": "Email Sending Write" }),
    );

    for sender in &senders {
        let key = &sender.key;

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
            ("SMTP_HOST", format!("{:?}", email::CLOUDFLARE_SMTP)),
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

fn zone(domain: &str) -> String {
    domain.replace(['.', '-'], "_")
}

fn account(domain: &str) -> String {
    format!("data.cloudflare_zone.{}.account.id", zone(domain))
}

fn forward_to(inbox: &str) -> String {
    format!(
        "${{cloudflare_email_routing_address.{}.email}}",
        inbox_key(inbox)
    )
}

fn inbox_key(inbox: &str) -> String {
    inbox
        .split('@')
        .next()
        .unwrap_or_default()
        .replace(['-', '.'], "_")
}
