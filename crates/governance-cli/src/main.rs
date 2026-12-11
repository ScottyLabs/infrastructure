use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::process;

use anyhow::Context;
use clap::{Parser, Subcommand};

use governance_core::loader::GovernanceData;
use governance_core::org::services;
use governance_core::validator;
use governance_schema::groups::Source;
use governance_tfgen::axes;
use governance_tfgen::codeowners;
use governance_tfgen::generators::grouper;
use governance_tfgen::projects;
use serde_json::json;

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
        Command::Schema { output_dir } => cmd_schema(&cli.data_dir, &output_dir),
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
        errors.extend(unknown_grouper_groups(&data));
        errors.extend(invalid_audiences(&data));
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

fn unknown_grouper_groups(data: &GovernanceData) -> Vec<String> {
    let known = grouper::group_paths(data);
    let file = data.dir.join("groups.yaml");

    let mut errors = Vec::new();
    for (name, group) in &data.groups {
        let fields = [
            ("members", Some(&group.members)),
            ("managers", group.managers.as_ref()),
        ];
        for (field, source) in fields {
            for path in source.into_iter().flat_map(Source::paths) {
                if !known.contains(path) {
                    errors.push(format!(
                        "{}: {name} {field}: unknown Grouper group {path}",
                        file.display()
                    ));
                }
            }
        }
    }

    errors
}

fn invalid_audiences(data: &GovernanceData) -> Vec<String> {
    let team_groups = grouper::team_groups(data);
    let groups_file = data.dir.join("groups.yaml");
    let channels_file = data.dir.join("channels.yaml");

    let mut errors = Vec::new();
    for (name, group) in &data.groups {
        if group.discord_role.is_some() && grouper::team_members(&team_groups, group).is_none() {
            errors.push(format!(
                "{}: {name}: a group with a Discord role must have one group of team members as its members",
                groups_file.display()
            ));
        }
    }

    for channel in &data.channels {
        let Some(name) = &channel.members else {
            continue;
        };

        let error = match data.groups.get(name) {
            None => format!("{name} is not a group in groups.yaml"),
            Some(group) if grouper::team_members(&team_groups, group).is_none() => {
                format!("{name}'s members aren't one group of team members")
            }
            Some(group) if channel.discord.is_some() && group.discord_role.is_none() => {
                format!("{name} has no Discord role")
            }
            Some(_) => continue,
        };
        errors.push(format!(
            "{}: {}: {error}",
            channels_file.display(),
            channel.slug
        ));
    }

    errors
}

fn stale_generated_files(data: &GovernanceData) -> anyhow::Result<Vec<String>> {
    let expected = schemas(data)?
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
    let output_dir = &generated_dir.join("tofu");

    std::fs::create_dir_all(".forgejo")?;
    std::fs::write(CODEOWNERS, codeowners::generate_codeowners(&data))?;
    eprintln!("wrote {CODEOWNERS}");

    for axis in axes::AXES {
        let dir = output_dir.join(axis.name);
        std::fs::create_dir_all(&dir)?;
        for (file, tf) in axes::files(axis, &data).map_err(anyhow::Error::msg)? {
            tf.write_to(&dir.join(file))?;
        }
    }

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

fn cmd_schema(data_dir: &Path, output_dir: &Path) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    std::fs::create_dir_all(output_dir)?;

    for (name, schema) in schemas(&data)? {
        std::fs::write(output_dir.join(name), schema)?;
    }

    eprintln!("wrote schemas to {}", output_dir.display());
    Ok(())
}

fn schemas(data: &GovernanceData) -> serde_json::Result<[(&'static str, String); 4]> {
    use governance_schema::{committees, team};

    Ok([
        ("channels.schema.json", channels_schema(data)?),
        (
            "team.schema.json",
            serde_json::to_string_pretty(&schemars::schema_for!(team::TeamFile))?,
        ),
        (
            "committees.schema.json",
            serde_json::to_string_pretty(&schemars::schema_for!(committees::CommitteesFile))?,
        ),
        ("groups.schema.json", groups_schema(data)?),
    ])
}

/// Limits `members` to groups of team members
fn channels_schema(data: &GovernanceData) -> serde_json::Result<String> {
    let mut schema = serde_json::to_value(schemars::schema_for!(
        governance_schema::channels::ChannelsFile
    ))?;

    let team_groups = grouper::team_groups(data);
    let audiences: Vec<&String> = data
        .groups
        .iter()
        .filter(|(_, group)| grouper::team_members(&team_groups, group).is_some())
        .map(|(name, _)| name)
        .collect();
    schema["$defs"]["OrgChannel"]["properties"]["members"] = json!({
        "description": "Group in groups.yaml to add to the channel",
        "type": "string",
        "enum": audiences,
        "errorMessage": "Not a group in groups.yaml made up of team members",
    });

    serde_json::to_string_pretty(&schema)
}

/// Limits `members` and `managers` to the groups governance creates
fn groups_schema(data: &GovernanceData) -> serde_json::Result<String> {
    let mut schema =
        serde_json::to_value(schemars::schema_for!(governance_schema::groups::GroupsFile))?;

    let defs = &mut schema["$defs"];
    defs["GrouperGroup"] = json!({
        "description": "Grouper group",
        "type": "string",
        "enum": grouper::group_paths(data),
        "errorMessage": "Unknown Grouper group",
    });
    defs["TeamGroup"] = json!({
        "type": "string",
        "enum": grouper::team_groups(data).into_keys().collect::<Vec<_>>(),
        "errorMessage": "A group with a Discord role must have one group of team members as its members",
    });
    defs["Source"] = json!({
        "anyOf": [
            { "$ref": "#/$defs/GrouperGroup" },
            { "type": "array", "items": { "$ref": "#/$defs/GrouperGroup" } },
        ],
    });
    defs["SyncedGroup"]["allOf"] = json!([
        {
            "if": {
                "required": ["aliases"],
                "properties": { "aliases": { "minItems": 1 } },
            },
            "then": {
                "properties": {
                    "kind": {
                        "const": "contact",
                        "errorMessage": "A group with aliases must be a contact group",
                    },
                },
            },
        },
        {
            "if": { "required": ["discord_role"] },
            "then": { "properties": { "members": { "$ref": "#/$defs/TeamGroup" } } },
        },
    ]);

    serde_json::to_string_pretty(&schema)
}

fn cmd_resolve_identities(data_dir: &Path) -> anyhow::Result<()> {
    let data = GovernanceData::load(data_dir)?;
    let client_id = std::env::var("KEYCLOAK_CLIENT_ID")
        .map_err(|_| anyhow::anyhow!("KEYCLOAK_CLIENT_ID not set"))?;
    let client_secret = std::env::var("KEYCLOAK_CLIENT_SECRET")
        .map_err(|_| anyhow::anyhow!("KEYCLOAK_CLIENT_SECRET not set"))?;

    let kc = governance_core::keycloak::KeycloakClient::connect(
        services::KEYCLOAK.base_url,
        services::KEYCLOAK.account,
        &client_id,
        &client_secret,
    )
    .map_err(|e| anyhow::anyhow!(e))?;

    let mut andrew_ids = data.all_members();
    andrew_ids.push(data.tech_director());
    andrew_ids.sort_unstable();
    andrew_ids.dedup();

    let forgejo_logins = forgejo_logins()?;

    let resolved: Vec<anyhow::Result<(String, serde_json::Value)>> = std::thread::scope(|s| {
        let kc = &kc;
        let forgejo_logins = &forgejo_logins;
        let lookups: Vec<_> = andrew_ids
            .iter()
            .map(|&andrew_id| s.spawn(move || resolve_identity(kc, forgejo_logins, andrew_id)))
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

/// Every Forgejo user's login, by user ID
fn forgejo_logins() -> anyhow::Result<HashMap<String, String>> {
    let mut logins = HashMap::new();

    for page in 1.. {
        let url = format!(
            "{}/api/v1/users/search?limit=50&page={page}",
            services::FORGEJO.base_url
        );
        let body: serde_json::Value = ureq::get(&url).call()?.body_mut().read_json()?;
        let users = body["data"]
            .as_array()
            .context("forgejo user search returned no data")?;
        if users.is_empty() {
            break;
        }

        for user in users {
            if let (Some(id), Some(login)) = (user["id"].as_i64(), user["login"].as_str()) {
                logins.insert(id.to_string(), login.to_string());
            }
        }
    }

    Ok(logins)
}

fn resolve_identity(
    kc: &governance_core::keycloak::KeycloakClient,
    forgejo_logins: &HashMap<String, String>,
    andrew_id: &str,
) -> anyhow::Result<(String, serde_json::Value)> {
    let mut links = kc
        .lookup_identity_links(andrew_id)
        .map_err(|e| anyhow::anyhow!(e))?;

    // Keycloak's linked login goes stale when a Forgejo user renames
    if let Some(id) = links.get("cmu-dev_id") {
        let login = forgejo_logins
            .get(id)
            .with_context(|| format!("no forgejo user has id {id}"))?;
        links.insert("cmu-dev".to_string(), login.clone());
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
