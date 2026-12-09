# Email

If your service sends mail, add `email` with the address it sends from and the [Google Group](google-groups.md) that receives replies. The address must be on a domain the project owns in Cloudflare. The group must be a `contact` group, either the project's own or an [organization group](google-groups.md#organization-groups):

```yaml
features:
  email:
    from: info@<domain>
    inbox: sl-<project>@andrew.cmu.edu
```

Governance writes the address, the group, and SMTP credentials to Vault on the `prod` profile as `EMAIL_FROM`, `EMAIL_INBOX`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, and `SMTP_PASSWORD`. The SMTP port uses implicit TLS. Mail you send isn't copied to the group, so add `EMAIL_INBOX` as a recipient if the group should see it.

Before adding `email`, set the group's "Who can post" to "Anyone on the web" so it accepts Cloudflare's verification email. The first apply sends that email to the group and fails to create the forwarding rule. Once someone in the group confirms it, apply again.

If the group rejected the email, change the setting, then press "Resend verification" next to the group in the domain's destination addresses on Cloudflare, at `https://dash.cloudflare.com/f8b0a968c44462e7f9128ad43151d2c4/email-service/routing/<zone>/destination-addresses`. Cloudflare only allows a resend 5 minutes after the last attempt.
