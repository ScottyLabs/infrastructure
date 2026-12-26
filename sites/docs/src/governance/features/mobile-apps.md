# Mobile Apps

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
