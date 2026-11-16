use std::collections::BTreeSet;

use schemars::JsonSchema;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct TeamFile {
    pub team: Team,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct GroupFields {
    pub slug: String,
    pub name: String,
    pub description: Option<String>,
    pub public_url: Option<String>,
    #[serde(default)]
    pub members: BTreeSet<String>,
    #[serde(default)]
    pub repos: Vec<Repo>,
    #[serde(default)]
    pub channels: Vec<Channel>,
}

impl GroupFields {
    pub fn oidc_groups(&self) -> impl Iterator<Item = &str> {
        self.repos
            .iter()
            .filter_map(|r| r.features.oidc_client.as_ref())
            .flat_map(|o| o.groups.iter())
            .map(String::as_str)
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct Team {
    #[serde(flatten)]
    pub group: GroupFields,
    #[serde(default)]
    pub leads: BTreeSet<String>,
    #[serde(default)]
    pub projects: Vec<Project>,
}

impl Team {
    /// The team's leads and members, without its projects' members
    pub fn all_members(&self) -> impl Iterator<Item = &str> {
        self.leads
            .iter()
            .chain(self.group.members.iter())
            .map(String::as_str)
    }

    /// A project's members, which include the team's leads and members
    pub fn project_members<'a>(&'a self, project: &'a Project) -> impl Iterator<Item = &'a str> {
        self.all_members()
            .chain(project.group.members.iter().map(String::as_str))
    }

    /// The team's leads and members, and every project's members
    pub fn everyone(&self) -> impl Iterator<Item = &str> {
        self.all_members().chain(
            self.projects
                .iter()
                .flat_map(|p| p.group.members.iter().map(String::as_str)),
        )
    }

    pub fn groups(&self) -> impl Iterator<Item = &GroupFields> {
        std::iter::once(&self.group).chain(self.projects.iter().map(|p| &p.group))
    }

    // True when the team owns repos directly, not only through projects
    pub fn has_own_group(&self) -> bool {
        self.projects.is_empty() || !self.group.repos.is_empty()
    }

    // A project sharing the team's slug already provides the team's Keycloak group
    pub fn has_team_group(&self) -> bool {
        self.has_own_group()
            || !self
                .projects
                .iter()
                .any(|p| p.group.slug == self.group.slug)
    }

    pub fn repos(&self) -> impl Iterator<Item = &Repo> {
        self.groups().flat_map(|g| g.repos.iter())
    }

    pub fn channels(&self) -> impl Iterator<Item = &Channel> {
        self.groups().flat_map(|g| g.channels.iter())
    }

    /// Each project's slug and repos, or the team's own when it has no projects
    pub fn secret_namespaces(&self) -> impl Iterator<Item = (&str, &[Repo])> {
        let own = self
            .projects
            .is_empty()
            .then_some((self.group.slug.as_str(), self.group.repos.as_slice()));

        own.into_iter().chain(
            self.projects
                .iter()
                .map(|p| (p.group.slug.as_str(), p.group.repos.as_slice())),
        )
    }
}

/// The secret namespace whose repos include `repo`
pub fn secret_namespace_of<'a>(teams: &'a [TeamFile], repo: &str) -> Option<&'a str> {
    teams
        .iter()
        .flat_map(|t| t.team.secret_namespaces())
        .find(|(_, repos)| repos.iter().any(|r| r.name == repo))
        .map(|(slug, _)| slug)
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct Project {
    #[serde(flatten)]
    pub group: GroupFields,
    /// Google Groups synced with the project's members
    #[serde(default)]
    pub google_groups: Vec<GoogleGroup>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct GoogleGroup {
    /// Group address, such as sl-<project>@andrew.cmu.edu
    pub email: String,
    pub kind: GoogleGroupKind,
    /// Members set in Google Groups instead of Grouper
    #[serde(default)]
    pub manual: bool,
}

/// Posting is configured manually in Google Groups
#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, Serialize, JsonSchema)]
#[serde(rename_all = "lowercase")]
pub enum GoogleGroupKind {
    /// Open posting, with project members managing who else joins
    Discussion,
    /// Manager-only posting, with project members managing who else joins
    Announce,
    /// Open posting, with membership limited to the project's leads and members
    Contact,
}

/// A feature is enabled by its presence, an empty table enables it with defaults
#[derive(Debug, Clone, PartialEq, Default, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct Features {
    pub kennel: Option<KennelFeature>,
    pub sentry: Option<SentryFeature>,
    pub posthog: Option<PosthogFeature>,
    pub cdn: Option<CdnFeature>,
    pub oidc_client: Option<OidcClientFeature>,
    pub ai_gateway: Option<AiGatewayFeature>,
    pub docs: Option<DocsFeature>,
    pub mobile_app: Option<MobileAppFeature>,
    pub email: Option<EmailFeature>,
    pub lax: Option<LaxFeature>,
}

impl Features {
    // True when the repo provisions secrets into its secretspec namespace
    pub fn writes_secrets(&self) -> bool {
        self.oidc_client.is_some()
            || self.cdn.is_some()
            || self.posthog.is_some()
            || self.sentry.is_some()
            || self.ai_gateway.is_some()
            || self.email.is_some()
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct KennelFeature {}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct LaxFeature {}

#[derive(Debug, Clone, PartialEq, Default, Deserialize, Serialize, JsonSchema)]
#[serde(default, deny_unknown_fields)]
pub struct SentryFeature {
    /// Sentry platform slug for the project, e.g. "rust" or "python"
    #[serde(skip_serializing_if = "Option::is_none")]
    pub platform: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Default, Deserialize, Serialize, JsonSchema)]
#[serde(default, deny_unknown_fields)]
pub struct PosthogFeature {
    /// Events are captured by a server on behalf of visitors
    pub server_side: bool,
    /// The service queries its own events
    pub introspect: bool,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct CdnFeature {}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct EmailFeature {
    /// Sending address, such as info@<domain>
    pub from: String,
    /// Contact group of the project that receives replies, such as sl-<project>@andrew.cmu.edu
    pub inbox: String,
}

#[derive(Debug, Clone, PartialEq, Default, Deserialize, Serialize, JsonSchema)]
#[serde(default, deny_unknown_fields)]
pub struct OidcClientFeature {
    /// Also provision a Keycloak admin client with realm-management access
    pub admin: bool,
    /// Provision public clients without a client secret, e.g. for SPAs and mobile apps
    pub public: bool,
    /// Override the shared redirect URI for this repository's OIDC clients.
    pub redirect_uris: Option<Vec<String>>,
    /// Additional audiences included in access tokens, but not ID tokens.
    pub audiences: Vec<String>,
    /// Extra Keycloak groups to create under the project group, e.g. for the app's own roles.
    pub groups: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(default, deny_unknown_fields)]
pub struct AiGatewayFeature {
    /// Monthly budget in USD for the prod key
    pub prod_monthly_budget: f64,
    /// Monthly budget in USD for the key shared by staging, preview, and dev
    pub dev_monthly_budget: f64,
    /// Requests per minute for the prod key
    pub prod_rpm_limit: i64,
    /// Requests per minute for the shared non-prod key
    pub dev_rpm_limit: i64,
    /// Tokens per minute for the prod key
    pub prod_tpm_limit: i64,
    /// Tokens per minute for the shared non-prod key
    pub dev_tpm_limit: i64,
    /// Concurrent in-flight requests for the prod key
    pub prod_max_parallel_requests: i64,
    /// Concurrent in-flight requests for the shared non-prod key
    pub dev_max_parallel_requests: i64,
}

impl Default for AiGatewayFeature {
    fn default() -> Self {
        Self {
            prod_monthly_budget: 20.0,
            dev_monthly_budget: 5.0,
            prod_rpm_limit: 1000,
            dev_rpm_limit: 200,
            prod_tpm_limit: 4_000_000,
            dev_tpm_limit: 1_000_000,
            prod_max_parallel_requests: 100,
            dev_max_parallel_requests: 20,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct DocsFeature {}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct MobileAppFeature {
    /// Play Console package name
    pub google_play: String,
    /// App Store bundle ID, omitted when the app is published under another Apple developer account
    pub app_store: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct Repo {
    pub name: String,
    pub description: Option<String>,
    pub url: Option<String>,
    #[serde(default)]
    pub topics: Vec<String>,
    #[serde(default)]
    pub private: bool,
    #[serde(default)]
    pub features: Features,
}

#[derive(Debug, Clone, PartialEq, Deserialize, Serialize, JsonSchema)]
pub struct Channel {
    pub discord: Option<String>,
    pub slack: Option<String>,
}
