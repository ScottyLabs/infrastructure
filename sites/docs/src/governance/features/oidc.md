# OIDC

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

## Keycloak Groups

If your app needs roles beyond members and admins, list them as `groups` on `oidc_client`. Governance creates each one under the project group and leaves its membership to you:

```yaml
features:
  oidc_client:
    groups:
      - staff
```

For a project named `quest`, that creates `/projects/quest/staff` as an empty group. Add members in the [Keycloak admin console](https://idp.scottylabs.org/admin/master/console/#/scottylabs/groups) afterwards.

These groups appear in the OIDC `groups` claim like any other, so the app can authorize against `<PROJECT_GROUP>/staff`. Unlike the project's own groups, they don't give members access to any secrets in OpenBao.

## PKCE

Every OIDC client requires [PKCE](https://datatracker.ietf.org/doc/html/rfc7636) with the `S256` method, so Keycloak rejects any authorization request without a `code_challenge`. Most OIDC libraries handle this for you, including `openid-client` and `axum-oidc`, but a hand-built authorization URL has to add `code_challenge` and `code_challenge_method=S256` itself.

## Public Clients

Apps that can't keep a secret, like CLIs, SPAs, and mobile apps, should use a public client:

```yaml
features:
  oidc_client:
    public: true
```

Public clients authenticate with PKCE alone, so governance doesn't write `OIDC_CLIENT_SECRET`.
