# terraform-aws-rum

CloudWatch RUM (real-user monitoring) for a web application, typically the
shell of a micro-frontend site: an app monitor for the site's domains, the
browser's permission to send (a guest-only Cognito identity pool whose role
may send to this app monitor and nothing else), alarms on what real users
see, routed by severity, and, as data, everything the shell's build and the
site's Content-Security-Policy need.

```hcl
module "rum" {
  source  = "app.terraform.io/<org>/rum/aws"
  version = "~> 0.1"

  name    = "shop"
  domains = ["shop.example.com"] # the shell's host names (modules/cloudfront aliases)

  alarm_topic_arns = module.signals.topic_arns # keel-signals: severity => topic
}
```

Then, in the shell's build, start the web client with `web_client_config`
(`new AwsRum(application_id, application_version, region, config)` with the
npm package), and add `csp_sources` to the site's CSP, for example
`modules/cloudfront`'s `security_headers.content_security_policy`. Without the
CSP entries the browser blocks every event and RUM shows nothing.

## Requirements

| | |
|---|---|
| Terraform | `>= 1.9.0` (HCP Terraform workspace: Terraform version setting) |
| `hashicorp/aws` | `>= 6.57.1, < 7.0.0`. The per-resource `region` argument (6.x) places the app monitor, pool and alarms in `region` without a provider alias. Commit the lock file |
| Region | One where CloudWatch RUM is offered: London, Ireland, Frankfurt, N. Virginia and others ([Region list](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM.html)) |
| The deployer | `deployer_requirements.iam_policy`. `cw_log_enabled` adds `logs:PutResourcePolicy` on `*`, as RUM documents |
| The site | Its CSP admits `csp_sources`; the shell loads the web client with `web_client_config` |
| Alarm topics | SNS topics per severity (`modules/keel-signals`), in the app monitor's Region (not checked: see Limits) |

## What the module refuses

These fail at plan, with a message naming the field.

| Refused | Because |
|---|---|
| A name RUM rejects; no domain or more than 5; a domain with a scheme, port or path | `CreateAppMonitor`'s limits ([API](https://docs.aws.amazon.com/cloudwatchrum/latest/APIReference/API_CreateAppMonitor.html)) |
| `session_sample_rate` outside 0-1; a telemetry other than `errors`, `performance`, `http` | Same |
| `enable_xray` without `http` telemetry | The web client traces only HTTP telemetry: nothing would be traced, silently |
| `pages.included` together with `pages.excluded`; a page filter that is not a full URL; more than 50 per list | RUM refuses both lists together ([AppMonitorConfiguration](https://docs.aws.amazon.com/cloudwatchrum/latest/APIReference/API_AppMonitorConfiguration.html)) |
| `existing_identity_pool` without a pool, or a pool in another Region than the app monitor | RUM uses identity pools from its own Region only |
| A pool ID or guest role in a mode that does not use it | Dead configuration that reads as if it did something |
| A self-hosted web client over plain `http://`; a CDN version that is not a version path | The page would load script over HTTP; the CDN serves `3.x`, `3.2.x`, `3.2.1` |
| An alarm that is on with a severity that has no topic | It would notify nobody |
| An alarm on a metric the chosen telemetries never produce (LCP without `performance`) | It could never fire |
| More than 2000 extended metric definitions (`page_ids` x `metrics`) | RUM's limit per destination |

### Advisory checks

Each `check` warns without refusing. Name it in `acknowledged_checks` to
silence it; the decision is then listed in `output.governance`. All are silent
when `create = false`.

| Check | Warns when |
|---|---|
| `alarms_notify_someone` | `alarm_topic_arns` is empty: a release that breaks the site in browsers is seen only by whoever opens the console |
| `cookies_need_consent` | `allow_cookies = true`: `cwr_s` and `cwr_u` are set on every sampled visitor, which the consent banner and privacy notice must cover |
| `resource_urls_are_recorded` | `record_resource_urls = true`: every resource and API URL, with any personal data in it, is stored for 30 days |

## Behaviour: what the alarms catch on a micro-frontend site

RUM sees the site as users' browsers do, so it catches what synthetic checks
and server metrics miss: a remote entry that loads but throws, an API that
fails only for real sessions, a release that makes the page slow on real
devices. Every alarm reads the `AWS/RUM` metrics of this app monitor
(`application_name` = `name`) and only the sampled sessions.

| Alarm | Metric | Default | Catches |
|---|---|---|---|
| `js_errors_per_page_view` | `JsErrorCount` / `PageViewCount` | > 0.1, `warning` | A shell or micro-frontend release that throws in the browser, a remote entry whose shared dependency versions clash, a CDN serving a stale chunk |
| `http_5xx_per_page_view` | `Http5xxCount` / `PageViewCount` | > 0.05, `high` | APIs the micro-frontends call failing for real users. Only `fetch` and `XMLHttpRequest` calls: a `<script>` that fails to load is not an HTTP event |
| `lcp_p75_ms` | `WebVitalsLargestContentfulPaint` p75 | > 2500 ms, `warning` | The main content appearing late for a quarter of users: a heavy remote, a slow origin, a cache that stopped hitting |
| `inp_p75_ms` | `WebVitalsInteractionToNextPaint` p75 | off | The page reacting slowly to clicks and typing |
| `navigation_p90_ms` | `PerformanceNavigationDuration` p90 | off | Page loads slowing down |
| `min_sessions` | `SessionCount` sum, missing data breaches | off | The web client no longer reporting at all: a CSP change that blocks it, broken credentials, a shell release that dropped the snippet, or the site being down. Set it below the quietest period's sessions times `session_sample_rate` |

Rates are divided by page views, so a threshold holds whatever the traffic
or sample rate. No traffic is not an alarm, except for `min_sessions`.
Periods are 300 s, 2 of 3 breaching. Each alarm notifies the topic of its
severity on alarm and on recovery, and carries a `Severity` tag.

Per-micro-frontend metrics need extended metrics, below; the vended metrics
carry only `application_name`.

## Authorization: how the browser may send

`PutRumEvents` must be signed unless the app monitor has a resource-based
policy. The provider has no resource for that policy, so the module offers
the signed options
([authorization](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM-get-started-authorization.html)):

| `authorization.mode` | The module creates | The browser calls | Notes |
|---|---|---|---|
| `cognito` (default) | An identity pool allowing guest identities, basic flow off; a guest role trusted only by that pool's unauthenticated identities (`aud`, `amr`), allowed only `rum:PutRumEvents` on this app monitor | Cognito Identity (`GetId`, `GetCredentialsForIdentity`), the RUM data plane | The enhanced flow. Cognito also scopes guest sessions down to a list of services that includes `rum:PutRumEvents` ([guest scope-down](https://docs.aws.amazon.com/cognito/latest/developerguide/iam-roles.html)). Identity pools are free |
| `existing_identity_pool` | Nothing for authorization | Cognito Identity, plus STS when `guest_role_arn` is set (basic flow) | Attach `put_events_policy` to the pool's unauthenticated role |
| `app_credentials` | Nothing | The data plane only | The application passes credentials with `setAwsCredentials`; the role behind them needs `put_events_policy` |

The guest credentials are public by design: anyone who loads the page can
send events to this app monitor, and only that. The cost of abuse is the
ingestion bill (COSTS.md); a WAF in front of the site does not cover calls to
the RUM data plane.

## Content Security Policy and the web client

`csp_sources` lists exactly the origins the web client needs
([web client CSP](https://github.com/aws-observability/aws-rum-web/blob/main/docs/troubleshooting.md)):

| Directive | Entries |
|---|---|
| `connect_src` | `https://dataplane.rum.<region>.amazonaws.com`; `https://cognito-identity.<region>.amazonaws.com` with an identity pool; `https://sts.<region>.amazonaws.com` with the basic flow |
| `script_src` | `web_client.delivery = npm`: none. `cdn`: `https://client.rum.us-east-1.amazonaws.com` and the snippet's `'sha256-...'`. `self_hosted`: the file's origin (or `'self'`) and the hash |

With `cdn` or `self_hosted`, `web_client_snippet` is the inline loader; put it
in the shell's `<head>` as `<script>SNIPPET</script>` exactly, since the hash
in `script_src` is of those bytes. The default, `npm`, bundles the client into
the shell: no third-party script origin, no inline script, not blocked by ad
blockers. `connect_src` is known at plan, so a distribution can take it
without a dependency cycle (RUM takes the domain, not the distribution).

`web_client_config.config` carries `sessionSampleRate`, `telemetries`,
`allowCookies`, `enableXRay` and `recordResourceUrl` with the app monitor's
values: the web client samples in the browser, so the two must agree. The
web client's own default endpoint is in us-west-2; the config always sets the
Region's endpoint.

## Extended metrics per micro-frontend

Set `extended_metrics.page_ids` to the micro-frontends' routes (page IDs are
`window.location.pathname` by default) and the module creates the CloudWatch
metrics destination. The definitions themselves have no provider resource:
`extended_metric_definitions` carries them, with the event patterns RUM
requires for each metric, and the `aws rum batch-create-rum-metric-definitions`
command to apply them once after the apply
([MetricDefinitionRequest](https://docs.aws.amazon.com/cloudwatchrum/latest/APIReference/API_MetricDefinitionRequest.html)).
They are then `AWS/RUM` metrics with a `PageId` dimension, for a dashboard or
alarm per micro-frontend. RUM does not charge for extended metrics of its
default metrics.

## Data, privacy and retention

| What | Default | Why |
|---|---|---|
| Sessions recorded | 10% | Cost scales with it; 10% is plenty for error rates and percentiles on a busy site |
| Cookies | off | Without them RUM still records browsers, devices, pages, errors and web vitals; with them it counts users and sessions and shows journeys, and the site needs consent for them |
| Resource URLs | not recorded | URLs can carry personal data |
| Retention | 30 days in RUM, fixed | `cw_log_enabled` copies events to a log group RUM creates with 30 days' retention; change that retention outside Terraform if an audit needs longer |
| Custom events | refused | On with `custom_events`; never put personal data in them |

## Replacement

`name` forces a new app monitor (provider 6.57.1: `ForceNew`), and with it a
new identity pool and guest role (their names derive from it; the pool name
is `ForceNew` too). The new app monitor has a new ID and the new pool a new
ID: the shell must be rebuilt with the new `web_client_config` before the old
ones disappear, or browsers send to a monitor that no longer exists. Every
other input updates in place.

## Examples

| Example | Shows |
|---|---|
| [`basic`](examples/basic) | The smallest useful call with the default alarms |
| [`complete`](examples/complete) | Every input: CDN loader and its hash, cookies acknowledged, X-Ray, custom events, log copies, extended metrics, every alarm, a permissions boundary |
| [`mfe-observability`](examples/mfe-observability) | With `modules/keel-signals` topics and `modules/cloudfront`, whose CSP is built from `csp_sources` |

## Most-used inputs

The registry's Inputs tab is the reference.

| Name | Default | Notes |
|---|---|---|
| `name` | required | App monitor name; replaces everything when changed |
| `domains` | required | 1-5 host names the shell is served from |
| `region` | provider's | Region of the app monitor, pool and alarms |
| `session_sample_rate` | `0.1` | Share of sessions recorded; the bill scales with it |
| `telemetries` | errors, performance, http | What is recorded |
| `allow_cookies` | `false` | User and session counts, journeys; needs consent |
| `record_resource_urls` | `false` | Resource URLs in events |
| `authorization` | `cognito` | Who lets the browser send |
| `web_client` | `npm` | How the shell loads the client; decides `script_src` |
| `pages` | `{}` | Favourite, included or excluded pages |
| `extended_metrics` | `{}` | Per-route metrics |
| `alarm_topic_arns` | `{}` | severity => SNS topic; empty means no alarms |
| `alarms` | three on | Thresholds and severities |
| `tags` | `{}` | On every resource |
| `acknowledged_checks` | `[]` | Advisory checks you have decided to live with |

## Contract outputs

| Output | For |
|---|---|
| `web_client_config` | The shell's build: application ID, version, Region, endpoint, identity pool, sample rate, telemetries, and `config`, the web client's configuration object |
| `web_client_snippet` | The inline loader for `cdn` and `self_hosted` delivery |
| `csp_sources` | `{ connect_src, script_src }` for the site's CSP |
| `put_events_policy` | The only permission a browser's role needs, for an existing pool or application credentials |
| `extended_metric_definitions` | The per-page metric definitions and the command that applies them |
| `app_monitor` | `id`, `arn`, `name`, `region`, `cw_log_group` |
| `alarms` | Per alarm: name, ARN, severity, topic |
| `deployer_requirements` | The apply role's IAM policy |
| `governance` | The posture as data: authorization flow, sampling, privacy switches, retention, alarms, acknowledged checks |
| `verify_commands` | CloudShell: the app monitor, the pool's roles, whether sessions arrive, the site's CSP header, destinations, alarm states |

## Limits

- **Never applied against real AWS in this repository.** `terraform validate`
  passes on the newest 6.x; the plan tests run against a mocked provider, and
  6.57.1 is not a CI leg. What forces replacement is read from the provider
  source at v6.57.1. Not checked against AWS in particular: that alarms can
  notify topics in another Region (keep them in the app monitor's Region);
  that `AWS/RUM` metrics support the `p75`/`p90` statistics the latency
  alarms use and are published in the app monitor's Region; that the
  `deployer_requirements` action list is complete for every update path; the
  generated extended metric definitions against the API; and that the
  console's own snippet for a module-created pool works (use
  `web_client_config`, which omits `guestRoleArn` so the client stays on the
  enhanced flow the pool allows).
- **Not offered:** resource-based (public) app monitor policies and unsigned
  ingestion (no provider resource at 6.57.1); metric definitions as resources;
  JavaScript source-map unminification; mobile platforms; the CloudWatch
  Evidently destination; a customer managed key for the event copies (the
  log group is RUM's).
- **Account quotas:** 50 app monitors and 50 RUM events per second per
  account and Region by default, both adjustable
  ([quotas](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM-quotas.html)).
  Events above the rate are not ingested: raise the quota before a busy site
  goes to a high sample rate.
- **Commercial partition.** The web client builds its endpoints on
  `amazonaws.com`.
- **Ad blockers** may block the CDN loader (`cdn` delivery); `npm` and
  `self_hosted` avoid it.

## Versioning and support

Semantic versioning, tags `rum-vX.Y.Z`. Breaking: removed or renamed inputs
and outputs, new required inputs, changed defaults, an update that becomes a
replacement, an address change, a raised Terraform or provider floor. A
deprecated input keeps working, with a warning in its description, for at
least one minor release before a major removes it. `moved` blocks are never
deleted, so a workspace can skip versions.
Supported: Terraform 1.9 to latest; `hashicorp/aws` 6.57.1 to the newest 6.x.
[CHANGELOG.md](CHANGELOG.md), [COSTS.md](COSTS.md).
