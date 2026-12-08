use std::path::PathBuf;

#[derive(Debug, thiserror::Error)]
pub enum GovernanceError {
    #[error("failed to read {path}: {source}")]
    ReadFile {
        path: PathBuf,
        source: std::io::Error,
    },

    #[error("failed to parse {path}: {source}")]
    ParseYaml {
        path: PathBuf,
        source: Box<serde_saphyr::Error>,
    },

    #[error("missing tech.yaml in {0}")]
    MissingTechFile(PathBuf),

    #[error("missing committees.yaml in {0}")]
    MissingCommitteesFile(PathBuf),

    #[error("missing grouper.yaml in {0}")]
    MissingGrouperFile(PathBuf),

    #[error("no team files found in {0}")]
    NoTeamFiles(PathBuf),

    #[error("validation failed")]
    Validation(Vec<ValidationError>),
}

#[derive(Debug, thiserror::Error)]
pub enum ValidationError {
    #[error("duplicate team slug: {0}")]
    DuplicateTeamSlug(String),

    #[error("duplicate slug: {0} (only a team's primary project may reuse the team slug)")]
    DuplicateSlug(String),

    #[error("duplicate repo name: {0}")]
    DuplicateRepoName(String),

    #[error("team {team}: lead {lead} also listed as member")]
    LeadAlsoMember { team: String, lead: String },

    #[error("repo {repo}: invalid oidc group {name:?} (use lowercase letters, digits, and dashes)")]
    InvalidOidcGroup { repo: String, name: String },

    #[error("repo {repo}: oidc group {name} is reserved by governance")]
    ReservedOidcGroup { repo: String, name: String },

    #[error("group {group}: duplicate oidc group {name}")]
    DuplicateOidcGroup { group: String, name: String },

    #[error("committees.yaml: invalid slug at {0} (use lowercase letters, digits, and dashes)")]
    InvalidCommitteeSlug(String),

    #[error("committees.yaml: {0} is reserved by governance")]
    ReservedCommitteeSlug(String),

    #[error(
        "project {project}: invalid google group {email:?} (use a lowercase @andrew.cmu.edu address)"
    )]
    InvalidGoogleGroup { project: String, email: String },

    #[error("google group {0} is declared more than once")]
    DuplicateGoogleGroup(String),

    #[error(
        "repo {repo}: invalid email sender {from:?} (use a lowercase address on a project domain)"
    )]
    InvalidEmailSender { repo: String, from: String },

    #[error("repo {repo}: {from} is on {domain}, which infrastructure sends from")]
    ReservedEmailDomain {
        repo: String,
        from: String,
        domain: String,
    },

    #[error("email sender {0} is declared more than once")]
    DuplicateEmailSender(String),

    #[error("repo {repo}: email inbox {inbox} is not a contact google group of its project")]
    InvalidEmailInbox { repo: String, inbox: String },

    #[error("{0:?} is not a valid address or *@scottylabs.org")]
    InvalidAlias(String),

    #[error("{0} forwards to more than one google group")]
    DuplicateAlias(String),

    #[error("{0} is both a google group's alias and an app's email sender")]
    AliasIsSender(String),

    #[error("google group {0} has aliases but is not a contact group")]
    AliasedGroupNotContact(String),

    #[error("repo {repo}: secrets at secretspec/{repo} but policy grants secretspec/{policy}")]
    SecretNamespaceMismatch { repo: String, policy: String },

    #[error("repo {repo} in team {team} uses secrets but is not in a project")]
    SecretHasNoPolicy { repo: String, team: String },

    #[error("forge not configured: {0}")]
    ForgeNotConfigured(String),

    #[error("DISCORD_TOKEN not set")]
    MissingDiscordToken,

    #[error("SLACK_TOKEN not set")]
    MissingSlackToken,

    #[error("discord channel {channel_id} does not exist or is inaccessible")]
    DiscordChannelNotFound { channel_id: String },

    #[error("slack channel {channel_id} does not exist or is inaccessible")]
    SlackChannelNotFound { channel_id: String },

    #[error("discord API error: {0}")]
    DiscordApiError(String),

    #[error("slack API error: {0}")]
    SlackApiError(String),

    #[error("KEYCLOAK_CLIENT_ID and KEYCLOAK_CLIENT_SECRET must be set")]
    MissingKeycloakCredentials,

    #[error("andrew id {user} not found in keycloak")]
    KeycloakUserNotFound { user: String },

    #[error("user {user} has not linked their {provider} account in keycloak")]
    MissingIdentityLink { user: String, provider: String },

    #[error("user {user}'s keycloak account is not backed by CMU LDAP")]
    NotInCmuLdap { user: String },

    #[error("user {user} linked Apple with Hide My Email")]
    PrivateRelayAppleEmail { user: String },

    #[error("keycloak API error: {0}")]
    KeycloakApiError(String),
}
