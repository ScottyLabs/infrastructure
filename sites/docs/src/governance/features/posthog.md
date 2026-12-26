# PostHog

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
