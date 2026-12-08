# Sentry

If your service reports errors to Sentry, add `sentry` to its `features` in governance. It creates a Sentry project and writes the project DSN to Vault as `SENTRY_DSN` on the `prod` profile.

Read `SENTRY_DSN` at startup and pass it to the Sentry SDK to turn on error reporting, following [Sentry's setup guide](https://docs.sentry.io/platforms/). Without a DSN, in local development and previews, the SDK stays inert.

Set `platform` in the feature to label the project's SDK in Sentry (for example `rust`, `deno`, `python`, or `other` when Sentry has no matching SDK).
