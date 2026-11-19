use std::path::{Path, PathBuf};
use std::process;

use anyhow::Context;
use clap::{Parser, Subcommand};

use governance_core::loader::GovernanceData;
use governance_core::validator;
use governance_tfgen::axes;
use governance_tfgen::codeowners;
use governance_tfgen::generators::{
    app_store, cdn, discord, email, forgejo, github, google_groups, google_play, grouper,
    identities, keycloak, litellm, matrix_bridges, openbao, posthog, sentry, slack,
};
use governance_tfgen::projects;
use governance_tfgen::tf_json::TfJsonFile;

const CODEOWNERS: &str = ".forgejo/CODEOWNERS";
const SCHEMAS_DIR: &str = "schemas";

#[derive(Parser)]
#[command(name = "governance", about = "ScottyLabs governance CLI")]
struct Cli {
    #[arg(long, default_value = "data")]
    data_dir: PathBuf,

    #[command(subcommand)]
    command: Command,
}

#[derive(Clone, Copy, PartialEq, Eq, clap::ValueEnum)]
enum Checks {
    /// Data rules, CODEOWNERS, and schemas
    Offline,
    /// Discord, Slack, and Keycloak
    Online,
}

#[derive(Subcommand)]
enum Command {
    Validate {
        #[arg(long)]
        only: Option<Checks>,
    },
    Generate {
        #[arg(long, default_value = "generated")]
        output_dir: PathBuf,
    },
    Atlantis {
        /// Base branch's `generate` output
        #[arg(long)]
        base: Option<PathBuf>,
        #[arg(long, default_value = "generated")]
        output_dir: PathBuf,
    },
    Schema {
        #[arg(long, default_value = SCHEMAS_DIR)]
        output_dir: PathBuf,
    },
    ResolveIdentities,
    GenerateBridgeIdentityMap {
        #[arg(
            long,
            default_value = "../../infrastructure/services/matrix/bridge-identity-map.json"
        )]
        output: PathBuf,
    },
    SlackInvite {
        #[arg(long)]
        channel: String,
        #[arg(long)]
        user: String,
    },
    SlackKick {
        #[arg(long)]
        channel: String,
        #[arg(long)]
        user: String,
    },
    SlackJoin {
        #[arg(long)]
        channel: String,
    },
    SlackLeave {
        #[arg(long)]
        channel: String,
    },
    NixbotEnable {
        #[arg(long)]
        url: String,
        /// `owner/name` on Forgejo
        #[arg(long)]
        repo: String,
    },
    Projects,
    PosthogInvite {
        #[arg(long)]
        dry_run: bool,
    },
}

fn main() -> anyhow::Result<()> {
    let _ = dotenvy::dotenv();
    let cli = Cli::parse();

    match cli.command {
        Command::Validate { only } => cmd_validate(&cli.data_dir, only),
        Command::Generate { output_dir } => cmd_generate(&cli.data_dir, &output_dir),
        Command::Atlantis { base, output_dir } => cmd_atlantis(&output_dir, base.as_deref()),
        Command::Schema { output_dir } => cmd_schema(&output_dir),
        Command::GenerateBridgeIdentityMap { output } => {
            cmd_bridge_identity_map(&cli.data_dir, &output)
        }
        Command::ResolveIdentities => cmd_resolve_identities(&cli.data_dir),
        Command::Projects => cmd_projects(&cli.data_dir),
        Command::PosthogInvite { dry_run } => cmd_posthog_invite(&cli.data_dir, dry_run),
        Command::SlackInvite { channel, user } => cmd_slack_invite(&channel, &user),
        Command::SlackKick { channel, user } => cmd_slack_kick(&channel, &user),
        Command::SlackJoin { channel } => cmd_slack_join(&channel),
        Command::SlackLeave { channel } => cmd_slack_leave(&channel),
        Command::NixbotEnable { url, repo } => cmd_nixbot_enable(&url, &repo),
    }
}

fn cmd_validate(data_dir: &Path, only: Option<Checks>) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;

    let mut errors = Vec::new();
    if only != Some(Checks::Online) {
        errors.extend(
            validator::validate_offline(&data)
                .iter()
                .map(ToString::to_string),
        );
        errors.extend(stale_generated_files(&data)?);
    }
    if only != Some(Checks::Offline) {
        errors.extend(
            validator::validate_online(&data)
                .iter()
                .map(ToString::to_string),
        );
    }

    if errors.is_empty() {
        eprintln!("validation passed");
    } else {
        for err in &errors {
            eprintln!("error: {err}");
        }
        process::exit(1);
    }
    Ok(())
}

fn stale_generated_files(data: &GovernanceData) -> anyhow::Result<Vec<String>> {
    let expected = schemas()?
        .into_iter()
        .map(|(name, schema)| (Path::new(SCHEMAS_DIR).join(name), schema))
        .chain([(
            PathBuf::from(CODEOWNERS),
            codeowners::generate_codeowners(data),
        )]);

    let mut stale = Vec::new();
    for (path, contents) in expected {
        if std::fs::read_to_string(&path).ok().as_deref() != Some(contents.as_str()) {
            stale.push(format!(
                "{} is out of date, run .forgejo/scripts/regenerate.sh",
                path.display()
            ));
        }
    }

    Ok(stale)
}

fn cmd_generate(data_dir: &Path, generated_dir: &Path) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    let forgejo_url = data
        .tech
        .forgejo
        .as_ref()
        .context("tech.forgejo must be set in tech.yaml")?
        .url
        .as_str();
    let identity_locals = identities::generate_identity_locals();
    let output_dir = &generated_dir.join("tofu");
    std::fs::create_dir_all(output_dir)?;

    std::fs::create_dir_all(".forgejo")?;
    std::fs::write(CODEOWNERS, codeowners::generate_codeowners(&data))?;
    eprintln!("wrote {CODEOWNERS}");

    let shared = |name: &str| {
        let mut tf = TfJsonFile::default();
        axes::add_shared_data(&mut tf, name);
        tf
    };

    let dir = output_dir.join("keycloak");
    std::fs::create_dir_all(&dir)?;
    axes::framework("keycloak", &["keycloak", "vault"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    shared("keycloak_realm").write_to(&dir.join("data.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    keycloak::generate_groups(&data).write_to(&dir.join("keycloak_groups.tf.json"))?;
    keycloak::generate_group_memberships(&data)
        .write_to(&dir.join("keycloak_memberships.tf.json"))?;
    keycloak::generate_clients(&data).write_to(&dir.join("keycloak_clients.tf.json"))?;

    let dir = output_dir.join("git");
    std::fs::create_dir_all(&dir)?;
    axes::framework(
        "git",
        &["forgejo", "github", "restapi", "random", "null"],
        &[
            "kennel_webhook_url",
            "docs_webhook_url",
            "atlantis_repos",
            "nixbot_url",
        ],
        forgejo_url,
    )
    .write_to(&dir.join("providers.tf.json"))?;
    shared("forgejo_organization").write_to(&dir.join("data.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    forgejo::generate_repos(&data).write_to(&dir.join("forgejo_repos.tf.json"))?;
    forgejo::generate_teams(&data).write_to(&dir.join("forgejo_teams.tf.json"))?;
    forgejo::generate_team_memberships(&data).write_to(&dir.join("forgejo_memberships.tf.json"))?;
    forgejo::generate_push_mirrors(&data).write_to(&dir.join("forgejo_push_mirrors.tf.json"))?;
    forgejo::generate_kennel_webhooks(&data)
        .write_to(&dir.join("forgejo_kennel_webhooks.tf.json"))?;
    forgejo::generate_docs_webhooks(&data).write_to(&dir.join("forgejo_docs_webhooks.tf.json"))?;
    forgejo::generate_team_repos(&data).write_to(&dir.join("forgejo_team_repos.tf.json"))?;
    forgejo::generate_branch_protections(&data)
        .write_to(&dir.join("forgejo_branch_protections.tf.json"))?;
    forgejo::generate_nixbot_projects(&data).write_to(&dir.join("forgejo_nixbot.tf.json"))?;
    github::generate_repos(&data).write_to(&dir.join("github_repos.tf.json"))?;

    let dir = output_dir.join("openbao");
    std::fs::create_dir_all(&dir)?;
    axes::framework("openbao", &["vault"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;

    let mut openbao_data = shared("vault_auth_backend_oidc");
    axes::add_shared_data(&mut openbao_data, "vault_auth_backend_jwt");
    openbao_data.write_to(&dir.join("data.tf.json"))?;
    openbao::generate_project_policies(&data).write_to(&dir.join("openbao.tf.json"))?;
    openbao::generate_ci_identities(&data).write_to(&dir.join("openbao_ci.tf.json"))?;

    let dir = output_dir.join("google_groups");
    std::fs::create_dir_all(&dir)?;
    axes::framework("google_groups", &["google"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    google_groups::generate(&data).write_to(&dir.join("google_groups.tf.json"))?;

    let dir = output_dir.join("google_play");
    std::fs::create_dir_all(&dir)?;
    let developer_id = data
        .tech
        .google_play
        .as_ref()
        .map_or("", |gp| gp.developer_id.as_str());
    let mut framework = axes::framework("google_play", &["googleplay"], &[], forgejo_url);
    framework.add_variable(
        "googleplay_developer_id",
        serde_json::json!({ "type": "string", "default": developer_id }),
    );
    framework.write_to(&dir.join("providers.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    google_play::generate(&data).write_to(&dir.join("google_play.tf.json"))?;

    let dir = output_dir.join("app_store");
    std::fs::create_dir_all(&dir)?;
    axes::framework("app_store", &["apple"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    app_store::generate(&data).write_to(&dir.join("app_store.tf.json"))?;

    let dir = output_dir.join("discord");
    std::fs::create_dir_all(&dir)?;
    axes::framework("discord", &["discord"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    discord::generate(&data).write_to(&dir.join("discord.tf.json"))?;

    let dir = output_dir.join("slack");
    std::fs::create_dir_all(&dir)?;
    axes::framework("slack", &["null"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    identity_locals.write_to(&dir.join("identities.tf.json"))?;
    slack::generate(&data).write_to(&dir.join("slack.tf.json"))?;

    let dir = output_dir.join("posthog");
    std::fs::create_dir_all(&dir)?;
    axes::framework(
        "posthog",
        &["posthog", "vault"],
        &["posthog_host"],
        forgejo_url,
    )
    .write_to(&dir.join("providers.tf.json"))?;
    posthog::generate(&data).write_to(&dir.join("posthog.tf.json"))?;

    let dir = output_dir.join("sentry");
    std::fs::create_dir_all(&dir)?;
    axes::framework(
        "sentry",
        &["sentry", "vault"],
        &["sentry_organization"],
        forgejo_url,
    )
    .write_to(&dir.join("providers.tf.json"))?;
    sentry::generate(&data).write_to(&dir.join("sentry.tf.json"))?;

    let dir = output_dir.join("litellm");
    std::fs::create_dir_all(&dir)?;
    axes::framework("litellm", &["vault", "litellm"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    shared("litellm_master_key").write_to(&dir.join("data.tf.json"))?;
    litellm::generate(&data).write_to(&dir.join("litellm.tf.json"))?;

    let dir = output_dir.join("cdn");
    std::fs::create_dir_all(&dir)?;
    axes::framework(
        "cdn",
        &["garage", "vault"],
        &["cdn_base_url", "garage_s3_endpoint"],
        forgejo_url,
    )
    .write_to(&dir.join("providers.tf.json"))?;
    cdn::generate(&data).write_to(&dir.join("cdn.tf.json"))?;

    let dir = output_dir.join("matrix_bridges");
    std::fs::create_dir_all(&dir)?;
    axes::framework("matrix_bridges", &["synapse", "null"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    matrix_bridges::generate(&data).write_to(&dir.join("matrix_bridges.tf.json"))?;

    let dir = output_dir.join("email");
    std::fs::create_dir_all(&dir)?;
    axes::framework("email", &["cloudflare", "vault"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    shared("cloudflare_token").write_to(&dir.join("data.tf.json"))?;
    email::generate(&data).write_to(&dir.join("email.tf.json"))?;

    let dir = output_dir.join("grouper");
    std::fs::create_dir_all(&dir)?;
    axes::framework("grouper", &["grouper", "vault"], &[], forgejo_url)
        .write_to(&dir.join("providers.tf.json"))?;
    shared("grouper_password").write_to(&dir.join("data.tf.json"))?;
    grouper::generate(&data)
        .map_err(anyhow::Error::msg)?
        .write_to(&dir.join("grouper.tf.json"))?;

    eprintln!("wrote {}", generated_dir.display());
    Ok(())
}

fn cmd_atlantis(generated_dir: &Path, base: Option<&Path>) -> anyhow::Result<()> {
    let base_tofu = base.map(|base| base.join("tofu"));
    let changed = axes::changed_axes(&generated_dir.join("tofu"), base_tofu.as_deref())?;
    eprintln!("autoplanning: {}", changed.join(", "));

    let path = generated_dir.join("atlantis.yaml");
    std::fs::write(&path, axes::atlantis_yaml(&changed)?)?;
    eprintln!("wrote {}", path.display());
    Ok(())
}

fn cmd_schema(output_dir: &Path) -> anyhow::Result<()> {
    std::fs::create_dir_all(output_dir)?;

    for (name, schema) in schemas()? {
        std::fs::write(output_dir.join(name), schema)?;
    }

    eprintln!("wrote schemas to {}", output_dir.display());
    Ok(())
}

fn schemas() -> serde_json::Result<[(&'static str, String); 4]> {
    use governance_schema::{committees, grouper, team, tech};

    Ok([
        (
            "tech.schema.json",
            serde_json::to_string_pretty(&schemars::schema_for!(tech::TechFile))?,
        ),
        (
            "team.schema.json",
            serde_json::to_string_pretty(&schemars::schema_for!(team::TeamFile))?,
        ),
        (
            "committees.schema.json",
            serde_json::to_string_pretty(&schemars::schema_for!(committees::CommitteesFile))?,
        ),
        (
            "grouper.schema.json",
            serde_json::to_string_pretty(&schemars::schema_for!(grouper::GrouperFile))?,
        ),
    ])
}

fn cmd_bridge_identity_map(data_dir: &Path, output: &Path) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    governance_core::bridge_identity::write_bridge_identity_map(&data, output)
        .map_err(|e| anyhow::anyhow!(e))?;
    eprintln!("wrote {}", output.display());
    Ok(())
}

fn cmd_resolve_identities(data_dir: &Path) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    let keycloak_conf = data
        .tech
        .keycloak
        .as_ref()
        .ok_or_else(|| anyhow::anyhow!("keycloak not configured in tech.yaml"))?;

    let client_id = std::env::var("KEYCLOAK_CLIENT_ID")
        .map_err(|_| anyhow::anyhow!("KEYCLOAK_CLIENT_ID not set"))?;
    let client_secret = std::env::var("KEYCLOAK_CLIENT_SECRET")
        .map_err(|_| anyhow::anyhow!("KEYCLOAK_CLIENT_SECRET not set"))?;

    let kc = governance_core::keycloak::KeycloakClient::connect(
        &keycloak_conf.url,
        &keycloak_conf.realm,
        &client_id,
        &client_secret,
    )
    .map_err(|e| anyhow::anyhow!(e))?;

    let forgejo_url = data.tech.forgejo.as_ref().map(|f| f.url.as_str());

    let mut andrew_ids = data.all_members();
    andrew_ids.push(data.tech_director());
    andrew_ids.sort_unstable();
    andrew_ids.dedup();

    let resolved: Vec<anyhow::Result<(String, serde_json::Value)>> = std::thread::scope(|s| {
        let kc = &kc;
        let lookups: Vec<_> = andrew_ids
            .iter()
            .map(|&andrew_id| s.spawn(move || resolve_identity(kc, forgejo_url, andrew_id)))
            .collect();

        lookups
            .into_iter()
            .map(|lookup| lookup.join().expect("identity lookup panicked"))
            .collect()
    });

    let mut out = serde_json::Map::new();
    for entry in resolved {
        let (key, links) = entry?;
        out.insert(key, links);
    }

    println!(
        "{}",
        serde_json::to_string(&serde_json::Value::Object(out))?
    );

    Ok(())
}

fn resolve_identity(
    kc: &governance_core::keycloak::KeycloakClient,
    forgejo_url: Option<&str>,
    andrew_id: &str,
) -> anyhow::Result<(String, serde_json::Value)> {
    let mut links = kc
        .lookup_identity_links(andrew_id)
        .map_err(|e| anyhow::anyhow!(e))?;

    // Keycloak's linked login goes stale when a Forgejo user renames
    if let (Some(url), Some(id)) = (forgejo_url, links.get("cmu-dev_id").cloned()) {
        let body: serde_json::Value = ureq::get(&format!("{url}/api/v1/users/search?uid={id}"))
            .call()?
            .body_mut()
            .read_json()?;
        let login = body["data"][0]["login"]
            .as_str()
            .with_context(|| format!("no forgejo user has id {id}"))?;
        links.insert("cmu-dev".to_string(), login.to_string());
    }

    Ok((andrew_id.replace('-', "_"), serde_json::to_value(links)?))
}

fn cmd_projects(data_dir: &Path) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    print!("{}", projects::generate_projects(&data));
    Ok(())
}

fn cmd_posthog_invite(data_dir: &Path, dry_run: bool) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    governance_core::posthog::reconcile_invites(&data, dry_run).map_err(|e| anyhow::anyhow!(e))
}

fn cmd_slack_invite(channel: &str, user: &str) -> anyhow::Result<()> {
    governance_core::slack::invite(channel, user).map_err(|e| anyhow::anyhow!(e))
}

fn cmd_slack_kick(channel: &str, user: &str) -> anyhow::Result<()> {
    governance_core::slack::kick(channel, user).map_err(|e| anyhow::anyhow!(e))
}

fn cmd_slack_join(channel: &str) -> anyhow::Result<()> {
    governance_core::slack::join(channel).map_err(|e| anyhow::anyhow!(e))
}

fn cmd_slack_leave(channel: &str) -> anyhow::Result<()> {
    governance_core::slack::leave(channel).map_err(|e| anyhow::anyhow!(e))
}

fn cmd_nixbot_enable(url: &str, repo: &str) -> anyhow::Result<()> {
    governance_core::nixbot::enable(url, repo).map_err(|e| anyhow::anyhow!(e))
}
