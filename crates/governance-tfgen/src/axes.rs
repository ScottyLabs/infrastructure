use std::collections::BTreeMap;
use std::ffi::OsString;
use std::io::ErrorKind;
use std::path::Path;

use governance_core::loader::GovernanceData;
use governance_core::org::{endpoints, services};
use serde_json::{Map, Value, json};

use crate::generators::{self, identities};
use crate::providers::{
    APPLE, CLOUDFLARE, DISCORD, FORGEJO, GARAGE, GITHUB, GOOGLEGROUPS, GOOGLEPLAY, GROUPER,
    KEYCLOAK, LITELLM, NULL, POSTHOG, Provider, RANDOM, RESTAPI, SENTRY, SYNAPSE, VAULT, Var,
};
use crate::tf_json::TfJsonFile;

pub struct Axis {
    pub name: &'static str,
    pub providers: &'static [&'static Provider],
    /// Variables beyond the providers'
    pub vars: &'static [Var],
    /// Names passed to `add_shared_data`
    pub shared: &'static [&'static str],
    pub identities: bool,
}

const fn axis(
    name: &'static str,
    providers: &'static [&'static Provider],
    vars: &'static [Var],
    shared: &'static [&'static str],
    identities: bool,
) -> Axis {
    Axis {
        name,
        providers,
        vars,
        shared,
        identities,
    }
}

pub const AXES: &[Axis] = &[
    axis(
        "keycloak",
        &[&KEYCLOAK, &VAULT],
        &[],
        &["keycloak_realm"],
        true,
    ),
    axis(
        "forgejo",
        &[&FORGEJO],
        &[Var::empty_list("atlantis_repos")
            .described("Repos atlantis serves, set by infrastructure's atlantis service")],
        &["forgejo_organization"],
        true,
    ),
    axis("github", &[&GITHUB, &RESTAPI], &[], &[], false),
    axis(
        "forgejo_hooks",
        &[&RESTAPI, &RANDOM, &NULL],
        &[
            Var::default("kennel_webhook_url", endpoints::KENNEL_WEBHOOK),
            Var::default("docs_webhook_url", endpoints::DOCS_WEBHOOK),
            Var::default("nixbot_url", endpoints::NIXBOT),
        ],
        &[],
        false,
    ),
    axis(
        "openbao",
        &[&VAULT],
        &[],
        &["vault_auth_backend_oidc", "vault_auth_backend_jwt"],
        false,
    ),
    axis("google_group_settings", &[&GOOGLEGROUPS], &[], &[], false),
    axis("google_play", &[&GOOGLEPLAY], &[], &[], true),
    axis("app_store", &[&APPLE], &[], &[], true),
    axis("discord", &[&DISCORD], &[], &[], true),
    axis("slack", &[&NULL], &[], &[], true),
    axis(
        "posthog",
        &[&POSTHOG, &VAULT],
        &[Var::default("posthog_host", endpoints::POSTHOG_PROXY)],
        &[],
        false,
    ),
    axis(
        "sentry",
        &[&SENTRY, &VAULT],
        &[Var::default(
            "sentry_organization",
            services::SENTRY.account,
        )],
        &[],
        false,
    ),
    axis(
        "litellm",
        &[&VAULT, &LITELLM],
        &[],
        &["litellm_master_key"],
        false,
    ),
    axis(
        "cdn",
        &[&GARAGE, &VAULT],
        &[
            Var::default("cdn_base_url", endpoints::CDN),
            Var::default("garage_s3_endpoint", endpoints::S3),
        ],
        &[],
        false,
    ),
    axis("matrix_bridges", &[&SYNAPSE, &NULL], &[], &[], false),
    axis(
        "email",
        &[&CLOUDFLARE, &VAULT],
        &[],
        &["cloudflare_token"],
        false,
    ),
    axis(
        "grouper",
        &[&GROUPER, &VAULT],
        &[],
        &["grouper_password"],
        false,
    ),
];

/// Axes that plan without refreshing every resource
const SKIP_REFRESH: &[&str] = &["discord"];

/// Axes applied after `forgejo`, which creates the repos they configure
const AFTER_FORGEJO: &[&str] = &["github", "forgejo_hooks"];

pub fn files(
    axis: &Axis,
    data: &GovernanceData,
) -> Result<Vec<(&'static str, TfJsonFile)>, String> {
    let mut files = vec![("providers.tf.json", framework(axis))];

    if !axis.shared.is_empty() {
        let mut tf = TfJsonFile::default();
        for name in axis.shared {
            add_shared_data(&mut tf, name);
        }

        files.push(("data.tf.json", tf));
    }

    if axis.identities {
        files.push(("identities.tf.json", identities::generate_identity_locals()));
    }

    files.extend(generators::generate(axis.name, data)?);
    Ok(files)
}

fn backend_s3(axis: &str) -> Value {
    json!({
        "bucket": "tofu-state",
        "key": format!("governance/{axis}.tfstate"),
        "region": "us-east-1",
        "endpoints": { "s3": endpoints::GARAGE_S3 },
        "skip_credentials_validation": true,
        "skip_requesting_account_id": true,
        "skip_metadata_api_check": true,
        "skip_region_validation": true,
        "use_path_style": true,
    })
}

fn framework(axis: &Axis) -> TfJsonFile {
    let mut tf = TfJsonFile::default();

    let required: Map<String, Value> = axis
        .providers
        .iter()
        .map(|p| {
            let requirement = json!({ "source": p.source, "version": p.version });
            (p.name.to_string(), requirement)
        })
        .collect();
    tf.set_terraform(json!({
        "backend": { "s3": backend_s3(axis.name) },
        "required_providers": required,
    }));

    for p in axis.providers {
        if let Some(config) = p.config {
            tf.add_provider(p.name, config());
        }
    }

    let vars: BTreeMap<&str, &Var> = axis
        .providers
        .iter()
        .flat_map(|p| p.vars)
        .chain(axis.vars)
        .map(|v| (v.name, v))
        .collect();
    for (name, var) in vars {
        tf.add_variable(name, var.decl());
    }

    tf
}

fn add_shared_data(tf: &mut TfJsonFile, name: &str) {
    match name {
        "keycloak_realm" => tf.add_data(
            "keycloak_realm",
            "this",
            json!({ "realm": services::KEYCLOAK.account }),
        ),
        "forgejo_organization" => tf.add_data(
            "forgejo_organization",
            "this",
            json!({ "name": services::FORGEJO.account }),
        ),
        "vault_auth_backend_oidc" => {
            tf.add_data("vault_auth_backend", "oidc", json!({ "path": "oidc" }))
        }
        "vault_auth_backend_jwt" => {
            tf.add_data("vault_auth_backend", "jwt", json!({ "path": "jwt" }))
        }
        "litellm_master_key" => tf.add_ephemeral(
            "vault_kv_secret_v2",
            "litellm_master_key",
            json!({ "mount": "secret", "name": "infra/litellm-master-key" }),
        ),
        "cloudflare_token" => tf.add_ephemeral(
            "vault_kv_secret_v2",
            "cloudflare_token",
            json!({ "mount": "secret", "name": "infra/cloudflare-governance-email" }),
        ),
        "grouper_password" => tf.add_ephemeral(
            "vault_kv_secret_v2",
            "grouper_password",
            json!({ "mount": "secret", "name": "infra/grouper" }),
        ),
        other => panic!("unknown shared data source: {other}"),
    }
}

#[derive(serde::Serialize)]
struct AtlantisConfig {
    version: u8,
    parallel_plan: bool,
    parallel_apply: bool,
    abort_on_execution_order_fail: bool,
    projects: Vec<AtlantisProject>,
}

#[derive(serde::Serialize)]
struct AtlantisProject {
    name: String,
    dir: String,
    autoplan: Autoplan,
    apply_requirements: [&'static str; 2],
    execution_order_group: u8,
    #[serde(skip_serializing_if = "Option::is_none")]
    workflow: Option<&'static str>,
}

#[derive(serde::Serialize)]
struct Autoplan {
    enabled: bool,
    when_modified: [&'static str; 1],
}

/// Every axis when there is no base to compare against
pub fn changed_axes(head: &Path, base: Option<&Path>) -> std::io::Result<Vec<&'static str>> {
    let names = AXES.iter().map(|axis| axis.name);
    let Some(base) = base else {
        return Ok(names.collect());
    };

    let mut changed = Vec::new();
    for name in names {
        if tf_files(&head.join(name))? != tf_files(&base.join(name))? {
            changed.push(name);
        }
    }

    Ok(changed)
}

/// Ignores the state and plans Atlantis leaves beside the config
fn tf_files(dir: &Path) -> std::io::Result<BTreeMap<OsString, Vec<u8>>> {
    let mut files = BTreeMap::new();
    let entries = match std::fs::read_dir(dir) {
        Ok(entries) => entries,
        Err(e) if e.kind() == ErrorKind::NotFound => return Ok(files),
        Err(e) => return Err(e),
    };

    for entry in entries {
        let entry = entry?;
        let name = entry.file_name();
        if entry.file_type()?.is_file() && name.to_string_lossy().ends_with(".tf.json") {
            files.insert(name, std::fs::read(entry.path())?);
        }
    }

    Ok(files)
}

pub fn atlantis_yaml(autoplan: &[&str]) -> Result<String, serde_saphyr::SerializeError> {
    let config = AtlantisConfig {
        version: 3,
        parallel_plan: true,
        parallel_apply: true,
        abort_on_execution_order_fail: true,
        projects: AXES
            .iter()
            .map(|axis| axis.name)
            .map(|ax| AtlantisProject {
                name: ax.to_string(),
                dir: format!("generated/tofu/{ax}"),
                autoplan: Autoplan {
                    enabled: autoplan.contains(&ax),
                    // Any file in the repo, resolved from the axis dir
                    when_modified: ["../../../**/*"],
                },
                apply_requirements: ["mergeable", "undiverged"],
                execution_order_group: AFTER_FORGEJO.contains(&ax).into(),
                workflow: SKIP_REFRESH
                    .contains(&ax)
                    .then_some("governance-no-refresh"),
            })
            .collect(),
    };

    // Indents lists under their keys, as yamlfmt does
    let mut options = serde_saphyr::SerializerOptions::default();
    options.compact_list_indent = false;
    serde_saphyr::to_string_with_options(&config, options)
}
