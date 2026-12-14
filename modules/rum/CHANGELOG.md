# Changelog

All notable changes to this module. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Released as tags `rum-vX.Y.Z`.

## [0.1.0] - unreleased

### Added

- A CloudWatch RUM app monitor for 1-5 domains, in `region` or the
  provider's Region: session sample rate (default 0.1), telemetries, cookies
  (off), X-Ray, resource URL recording (off), page filters and favourites,
  custom events, event copies in CloudWatch Logs.
- `authorization`: a guest-only Cognito identity pool on the enhanced flow
  with a guest role allowed only `rum:PutRumEvents` on this app monitor
  (default), an existing identity pool, or credentials from the application.
  `guest_role` path and permissions boundary.
- `web_client`: npm, CDN or self-hosted delivery of the web client; outputs
  `web_client_config`, `web_client_snippet` and `csp_sources` (the origins
  and the snippet hash the site's CSP must admit).
- `extended_metrics`: the CloudWatch metrics destination and, as data, the
  per-page metric definitions with the command that applies them.
- `alarm_topic_arns` (keel-signals' `topic_arns` shape) and `alarms`: errors
  and failed calls per page view, LCP and INP p75, page load p90, and a
  minimum-sessions alarm for a client that stopped reporting.
- Outputs `app_monitor`, `identity_pool`, `alarms`, `put_events_policy`,
  `deployer_requirements`, `governance`, `verify_commands`.
- Refusals at plan for inputs RUM rejects, an existing pool in another
  Region, alarms without a topic or without the telemetry they read; advisory
  checks `alarms_notify_someone`, `cookies_need_consent`,
  `resource_urls_are_recorded`.
- `hashicorp/aws` `>= 6.57.1, < 7.0.0`: the per-resource `region` argument
  needs 6.x, and 6.57.1 is the floor the repository's other 6.x modules share.
