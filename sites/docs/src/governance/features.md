# Enabling Features

Add your repository to its team's file in `data/teams/` and list the features you want under `features`. Use `{}` for a feature with its default options.

```yaml
team:
  repos:
    - name: collie
      features:
        kennel: {}
        sentry: {}
        ai_gateway:
          prod_monthly_budget: 20.0
```

- `kennel` provisions the webhook that connects your repository to [kennel](https://docs.kennel.scottylabs.org) for deployments
- `sentry` creates a Sentry project and writes its DSN to Vault as `SENTRY_DSN` on the `prod` profile; set `platform` (for example `rust`, `deno`, or `python`) to label the project's SDK
- `posthog` creates a PostHog project and writes its key and host to Vault as `PUBLIC_POSTHOG_KEY` and `PUBLIC_POSTHOG_HOST` on the `prod` profile
- `posthog` with `server_side: true` also parses browser, OS, and device from each event's user agent and keeps client IPs for location, for services that capture events from a server on behalf of visitors
- `posthog` with `introspect: true` also writes the project's ID to Vault as `POSTHOG_PROJECT_ID` on the `prod` profile, for services that query their own events
- `cdn` provisions a per-project public-read [Garage](https://garagehq.deuxfleurs.fr/) bucket and writes `CDN_S3_ENDPOINT`, `CDN_S3_BUCKET`, `CDN_ACCESS_KEY_ID`, `CDN_SECRET_ACCESS_KEY`, and `CDN_PUBLIC_URL` to Vault on the `prod` profile
- `oidc_client` provisions prod, staging, and dev Keycloak OIDC clients and writes `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `KEYCLOAK_URL`, `KEYCLOAK_REALM`, `OAUTH_RELAY_URL`, `PROJECT_GROUP`, and `PROJECT_ADMIN_GROUP` to Vault for each profile
- `oidc_client` with `admin: true` also provisions a service-account client with the `view-users`, `manage-users`, and `view-identity-providers` roles, written to Vault as `KEYCLOAK_ADMIN_CLIENT_ID` and `KEYCLOAK_ADMIN_CLIENT_SECRET`
- `oidc_client` with `groups` also creates extra Keycloak groups under the project group, left empty for you to manage
- `oidc_client` with `public: true` provisions public clients that have no secret, so `OIDC_CLIENT_SECRET` is not written
- `ai_gateway` creates budgeted [LiteLLM](https://docs.litellm.ai) API keys under your team and writes `LITELLM_API_KEY` and `LITELLM_BASE_URL` to Vault on every profile
- `docs` publishes the repository's `docs/` directory to the [documentation hub](https://docs.scottylabs.org)
- `mobile_app` grants your team access to its Play Console app and, if `app_store` is set, to App Store Connect
- `email` sends mail from a project domain, forwards replies to the project's `sl-<project>` group, and writes `EMAIL_FROM`, `EMAIL_INBOX`, and SMTP credentials to Vault on the `prod` profile
- `lax` stops requiring `nixbot/nix-build` to pass before a pull request can merge

### OIDC

`oidc_client` provisions a Keycloak OIDC client for each environment:

- prod uses the standard `<name>` OIDC client, preview and staging share `<name>-staging`, and dev uses `<name>-dev`
- prod, staging, and preview all share the `https://oauth.scottylabs.org/oauth2/callback` (Ricochet) relay, while dev uses the `http://localhost:8090/oauth2/callback` (local) relay that kennel runs with its [OAuth relay](https://docs.kennel.scottylabs.org/guides/local-development/#oauth-relay)

The OIDC client also adds the user's group memberships to the token as a `groups` claim, in full-path form like `/projects/<slug>`. Match it against `PROJECT_GROUP` to check that the user is on the project, and against `PROJECT_ADMIN_GROUP` to check that they're one of its leads.

For a native client, set `redirect_uris` to replace the shared callback URLs for all three clients. If you omit it, the environment defaults stay in place. `audiences` adds extra audiences to access tokens, but ID tokens still carry only the client audience. For example, Collar uses:

```yaml
features:
  oidc_client:
    public: true
    redirect_uris: ["http://127.0.0.1/callback"]
    audiences: [grafana, collar-broker]
```

Production [Ricochet](https://codeberg.org/anish/ricochet) requires HTTPS and an allowed return host. It accepts HTTP loopback targets only in development mode, so native clients such as Collar register their loopback callback directly.

These fields do not change the exported `OAUTH_RELAY_URL`, which still identifies the environment's relay.

### Keycloak Groups

If your app needs roles beyond members and admins, list them as `groups` on `oidc_client`. Governance creates each one under the project group and leaves its membership to you:

```yaml
features:
  oidc_client:
    groups:
      - staff
```

For a project named `quest`, that creates `/projects/quest/staff` as an empty group. Add members in the [Keycloak admin console](https://idp.scottylabs.org/admin/master/console/#/scottylabs/groups) afterwards.

These groups appear in the OIDC `groups` claim like any other, so the app can authorize against `<PROJECT_GROUP>/staff`. Unlike the project's own groups, they don't give members access to any secrets in OpenBao.

### PKCE

Every OIDC client requires [PKCE](https://datatracker.ietf.org/doc/html/rfc7636) with the `S256` method, so Keycloak rejects any authorization request without a `code_challenge`. Most OIDC libraries handle this for you, including `openid-client` and `axum-oidc`, but a hand-built authorization URL has to add `code_challenge` and `code_challenge_method=S256` itself.

### Public Clients

Apps that can't keep a secret, like CLIs, SPAs, and mobile apps, should use a public client:

```yaml
features:
  oidc_client:
    public: true
```

Public clients authenticate with PKCE alone, so governance doesn't write `OIDC_CLIENT_SECRET`.

### Sentry

If your service reports errors to Sentry, add `sentry` to its `features` in governance. It creates a Sentry project and writes the project DSN to Vault as `SENTRY_DSN` on the `prod` profile.

Read `SENTRY_DSN` at startup and pass it to the Sentry SDK to turn on error reporting, following [Sentry's setup guide](https://docs.sentry.io/platforms/). Without a DSN, in local development and previews, the SDK stays inert.

Set `platform` in the feature to label the project's SDK in Sentry (for example `rust`, `deno`, `python`, or `other` when Sentry has no matching SDK).

### PostHog

If your service sends product analytics to PostHog, add `posthog` to its `features` in governance. It creates a PostHog project and writes the project key and host to Vault as `PUBLIC_POSTHOG_KEY` and `PUBLIC_POSTHOG_HOST` on the `prod` profile.

Read them at startup and pass them to the PostHog SDK to turn on analytics. Without a key, in local development and previews, the SDK stays inert.

`PUBLIC_POSTHOG_HOST` is `https://v.scottylabs.org`, PostHog's managed reverse proxy on a ScottyLabs domain, so ad blockers that filter PostHog's own domains don't drop events. Pass it as the SDK's host (`api_host` in `posthog-js`). A browser frontend reads both at runtime, so also list them in kennel's [public values](https://docs.kennel.scottylabs.org/guides/deploying/#public-values).

In `posthog-js`, also set `ui_host` to `https://us.posthog.com`. Without it, the PostHog toolbar won't work on your site.

If your service captures events from a server on behalf of visitors (for example a redirect service sending one event per click), set `server_side`:

```yaml
features:
  posthog:
    server_side: true
```

This makes PostHog derive browser, OS, and device from the visitor's user agent instead of the server SDK's own values, and keeps client IPs for location and bot detection. On each event, set `$raw_user_agent` to the visitor's `User-Agent` header and `$ip` to their `CF-Connecting-IP` header.

It defaults to `false`, and only affects events from server SDKs, so `posthog-js` events in the same project are unchanged.

If your service reads its own events back through PostHog's [query API](https://posthog.com/docs/api/queries), set `introspect`:

```yaml
features:
  posthog:
    introspect: true
```

Governance writes the project's ID to Vault as `POSTHOG_PROJECT_ID` on the `prod` profile. Send queries to `https://us.posthog.com/api/projects/<POSTHOG_PROJECT_ID>/query/`.

From `ops+posthog@scottylabs.org`, [create a personal API key](https://us.posthog.com/settings/user-api-keys) with the "Performing analytics queries" scope preset (only Query Read), limited to your project, and store it on the `prod` profile:

```bash
secretspec set -P prod POSTHOG_PERSONAL_API_KEY
```

### CDN

If your service serves static assets from object storage, add `cdn` to its `features` in governance. It provisions a per-project [Garage](https://garagehq.deuxfleurs.fr/) bucket with website mode enabled and a scoped access key, then writes the S3 credentials and public URL to Vault on the `prod` profile.

Upload assets with the S3 credentials; they are publicly readable under `CDN_PUBLIC_URL` (`https://cdn.scottylabs.org/<repo>/`).

The CDN bucket is a single public bucket per project, for assets served to browsers. For private storage, enable `scottylabs.garage` in your flake instead, which gives each deployment its own bucket and `S3_*` credentials that kennel deletes when the deployment is torn down (see [infrastructure](https://docs.kennel.scottylabs.org/guides/deploying/#3-enable-infrastructure)).

### Email

If your service sends mail, add `email` with the address it sends from and the [Google Group](#google-groups) that receives replies. The address must be on a domain the project owns in Cloudflare, and the group must be one of the project's `contact` groups:

```yaml
features:
  email:
    from: info@<domain>
    inbox: sl-<project>@andrew.cmu.edu
```

Governance writes the address, the group, and SMTP credentials to Vault on the `prod` profile as `EMAIL_FROM`, `EMAIL_INBOX`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, and `SMTP_PASSWORD`. The SMTP port uses implicit TLS. Mail you send isn't copied to the group, so add `EMAIL_INBOX` as a recipient if the group should see it.

Before adding `email`, set the group's "Who can post" to "Anyone on the web" so it accepts Cloudflare's verification email. The first apply sends that email to the group and fails to create the forwarding rule. Once someone in the group confirms it, apply again.

If the group rejected the email, change the setting, then press "Resend verification" next to the group in the domain's destination addresses on Cloudflare, at `https://dash.cloudflare.com/f8b0a968c44462e7f9128ad43151d2c4/email-service/routing/<zone>/destination-addresses`. Cloudflare only allows a resend 5 minutes after the last attempt.

### AI Gateway

If your service calls language models, add `ai_gateway` to its `features` in governance. It creates two LiteLLM virtual keys under your team: one for prod, and a lower-budget key shared by staging, preview, and dev. Budgets are monthly, in USD, and configurable as feature settings:

```yaml
features:
  ai_gateway:
    prod_monthly_budget: 20.0 # default
    dev_monthly_budget: 5.0   # default
```

The key and the gateway URL are written to Vault on every profile.

Point any OpenAI- or Anthropic-compatible client at `LITELLM_BASE_URL` with `LITELLM_API_KEY` as the API key; the gateway offers the latest Anthropic, OpenAI, and xAI model in each tier and meters spend against your key. Keys are grouped under your team in LiteLLM for spend attribution.

The gateway also forwards requests under `/typesafe` to [TypeSafe](https://docs.typesafe.ai)'s API for Jev, so a TypeSafe client works with `LITELLM_BASE_URL/typesafe` as its base URL and `LITELLM_API_KEY` as its key.

### Mobile Apps

Store apps cannot be created through any API, so create the app in the [Play Console](https://play.google.com/console) first, then add `mobile_app` with its package name. If the iOS app is published under the ScottyLabs Apple developer account, create it in [App Store Connect](https://appstoreconnect.apple.com) and add its bundle ID as well:

```yaml
features:
  mobile_app:
    google_play: org.scottylabs.example
    app_store: org.scottylabs.example
```

Leave out `app_store` when the iOS app lives under CMU's Apple developer account.

On Google Play, governance grants your team the following access:

- members release to testing tracks, edit tester lists, and read crash and vitals data
- leads additionally release to production, manage the store listing and policy pages, and reply to reviews
- since the provider rejects users with no account-level permissions, everyone holds account-wide read on non-financial data

On the App Store, governance invites everyone on the team at the email of the Apple Account they linked in Keycloak, so each member must link Apple with "Share My Email" before the change can merge. Your team is granted the following access:

- members build, upload, and run internal TestFlight testing
- leads additionally submit releases, manage the store listing and pricing, run external TestFlight, and reply to reviews
- everyone can view analytics and sign builds, and since Apple shows every app to anyone who can sign, access isn't limited to your team's app

Service keys such as MapKit and push notification keys can only be created by the Tech Director.

### Lax

Pull requests into `main` must pass `nixbot/nix-build` before they merge. Add `lax` to drop that requirement:

```yaml
features:
  lax: {}
```

## Google Groups

A project can list CMU Google Groups for governance to keep in sync with its leads and members through [Grouper](grouper.md). Each group has a `kind` that decides who can post to it and who manages it:

```yaml
google_groups:
  - email: sl-<project>@andrew.cmu.edu
    kind: contact
```

| Kind | Managers | Who can post |
| -- | -- | -- |
| `contact` | tech director | Anyone on the web |
| `discussion` | tech director, leads, and members | Anyone on the web |
| `announce` | tech director, leads, and members | Group managers |

Every kind has the project's leads and members as members, including the parent team's. A project's `sl-<project>` group is its inbox and should be a `contact` group.

Request the group with Grouper management, then have its owner add `scottylabs-svc` to its `Owners-Include` group in Grouper. Governance sets the group's Grouper groups under `Apps:GoogleApps:andrew.cmu.edu:Groups:<group>`:

| Grouper group | Members |
| -- | -- |
| `Owners-Include` | `access:sl-admin` and `scottylabs-svc` |
| `Managers-Include` | the tech director, plus the project's members for `discussion` and `announce` |
| `Members-Include` | `committees:tech:teams:<project>:members` |

Grouper controls the group's members, so people outside the project can't be added. Governance doesn't manage the group's settings, so set them manually in [Google Groups](https://groups.google.com) to match its kind before adding it:

| Setting | `contact` | `discussion` | `announce` |
| -- | -- | -- | -- |
| Who can see group | Organization members | Organization members | Organization members |
| Who can join group | Only invited users | Only invited users | Only invited users |
| Who can modify group details | Group managers | Group managers | Group managers |
| Who can view conversations | Group members | Group members | Group members |
| Who can post | Anyone on the web | Anyone on the web | Group managers |
| Who can view members | Group members | Group members | Group members |
| Who can manage members | Group managers | Group managers | Group managers |
| Who can modify custom roles | Group managers | Group managers | Group managers |
| Who can contact group owners | Group members | Group members | Group members |
| Who can view member email addresses | Group members | Group members | Group members |
| Allow email posting | On | On | On |
| Allow web posting | On | On | On |
| Conversation history | On | On | On |
| Collaborative inbox | On | Off | Off |
| Who can reply privately to authors | Group members | Group members | Group members |
| Who can attach files | Anyone on the web | Anyone on the web | Group managers |
| Who can moderate content | Group managers | Group managers | Group managers |
| Who can moderate metadata | Group members | Group managers | Group managers |
| Who can post as group | Group members | Group managers | Group managers |
| Default sender | Group address | Author's address | Group address |
| Subject prefix | `[sl-<project>]` | `[<group>]` | `[<group>]` |
| Post replies to | The author of the message only | All group members | The author of the message only |
| Conversation mode | On | On | On |

Replies sent with "Reply all" also reach the group, so other members see them.

### Manual groups

Groups that haven't been converted to Grouper yet have `manual: true`. Governance sets their members directly in Google Groups, which requires `scottylabs-svc@andrew.cmu.edu` as one of the group's managers, and managers of `discussion` and `announce` groups can add people outside the project. This option will be removed once every group is converted.

## Documentation

Add `docs` to publish the repository's `docs/` directory to the [documentation hub](https://docs.scottylabs.org).
