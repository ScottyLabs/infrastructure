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
- [`sentry`](sentry.md) creates a Sentry project and writes its DSN to Vault as `SENTRY_DSN` on the `prod` profile; set `platform` (for example `rust`, `deno`, or `python`) to label the project's SDK
- [`posthog`](posthog.md) creates a PostHog project and writes its key and host to Vault as `PUBLIC_POSTHOG_KEY` and `PUBLIC_POSTHOG_HOST` on the `prod` profile
- `posthog` with `server_side: true` also parses browser, OS, and device from each event's user agent and keeps client IPs for location, for services that capture events from a server on behalf of visitors
- `posthog` with `introspect: true` also writes the project's ID to Vault as `POSTHOG_PROJECT_ID` on the `prod` profile, for services that query their own events
- [`cdn`](cdn.md) provisions a per-project public-read [Garage](https://garagehq.deuxfleurs.fr/) bucket and writes `CDN_S3_ENDPOINT`, `CDN_S3_BUCKET`, `CDN_ACCESS_KEY_ID`, `CDN_SECRET_ACCESS_KEY`, and `CDN_PUBLIC_URL` to Vault on the `prod` profile
- [`oidc_client`](oidc.md) provisions prod, staging, and dev Keycloak OIDC clients and writes `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `KEYCLOAK_URL`, `KEYCLOAK_REALM`, `OAUTH_RELAY_URL`, `PROJECT_GROUP`, and `PROJECT_ADMIN_GROUP` to Vault for each profile
- `oidc_client` with `admin: true` also provisions a service-account client with the `view-users`, `manage-users`, and `view-identity-providers` roles, written to Vault as `KEYCLOAK_ADMIN_CLIENT_ID` and `KEYCLOAK_ADMIN_CLIENT_SECRET`
- `oidc_client` with `groups` also creates extra Keycloak groups under the project group, left empty for you to manage
- `oidc_client` with `public: true` provisions public clients that have no secret, so `OIDC_CLIENT_SECRET` is not written
- [`ai_gateway`](ai-gateway.md) creates budgeted [LiteLLM](https://docs.litellm.ai) API keys under your team and writes `LITELLM_API_KEY` and `LITELLM_BASE_URL` to Vault on every profile
- [`docs`](docs.md) publishes the repository's `docs/` directory to the [documentation hub](https://docs.scottylabs.org)
- [`mobile_app`](mobile-apps.md) grants your team access to its Play Console app and, if `app_store` is set, to App Store Connect
- [`email`](email.md) sends mail from a project domain, forwards replies to the project's `sl-<project>` group, and writes `EMAIL_FROM`, `EMAIL_INBOX`, and SMTP credentials to Vault on the `prod` profile
- [`lax`](lax.md) stops requiring `nixbot/nix-build` to pass before a pull request can merge

A project can also list [Google Groups](google-groups.md) for governance to keep in sync with its leads and members.
