# terraform-aws-synthetics

CloudWatch Synthetics canaries for sites and micro-frontends: a browser
heartbeat, a micro-frontend check that the shell renders cleanly and every
remote entry is served as code, HTTP API checks, and your own journeys. Each
canary gets its own least-privilege role, a log group with bounded retention,
encrypted artifacts that expire, and alarms routed by severity to the
keel-signals topics.

```hcl
module "synthetics" {
  source  = "app.terraform.io/<org>/synthetics/aws"
  version = "~> 0.1"

  name = "shop"
  canaries = {
    shell = {
      kind           = "mfe"
      shell_url      = "https://shop.example.com/"
      shell_selector = "#root"
      remote_entries = { catalog = "https://shop.example.com/catalog/remoteEntry.js" }
    }
  }
  alarm_topic_arns = module.signals.topic_arns # keel-signals
}
```

`name` and `canaries` are required. With nothing else set each canary runs
every 5 minutes on `syn-nodejs-puppeteer-19.0`, writes its artifacts to a
private, TLS-only bucket the module creates (SSE-S3, expired after 31 days),
logs to a group kept 30 days, alarms at severity `high` when fewer than 90% of
its runs succeed, and joins a Synthetics group named `shop`.

## Requirements

| | |
|---|---|
| Terraform | `>= 1.9.0` (HCP Terraform workspace: Terraform version setting) |
| `hashicorp/aws` | `>= 6.57.1, < 7.0.0`. The per-resource `region` argument (6.0) runs a canary, its log group and alarms in another Region without a provider alias |
| `hashicorp/archive` | `>= 2.7.1, < 3.0.0`. Builds the code zips during the apply; commit the lock file with both providers |
| Alarm topics | SNS topics per severity, in the canaries' Region (`keel-signals` `topic_arns`) |
| Keys (optional) | The statements in `kms_key_policy_requirements`, applied after the first apply creates the roles |
| The deployer | `deployer_requirements.iam_policy`: CreateCanary creates the canary's Lambda function with the deployer's own permissions |

## What it refuses at plan

Each would fail at apply, or succeed and watch nothing.

| Refused | Why |
|---|---|
| A field of another kind (`urls` on an `api` canary), a kind without its own fields, a `script` with both or neither of `file` and `s3_bucket` | It would be silently ignored, or the canary would have no code |
| A URL that is not absolute `http(s)://`; a status outside 100-599; a method other than GET, HEAD, POST, PUT, PATCH, DELETE, OPTIONS; an `ignored_console_errors` entry that is not a regular expression | The generated script would throw on every run |
| A schedule other than `rate(1 minute)` … `rate(60 minutes)`, `rate(1 hour)`, `rate(0 minutes)` or `cron(...)` | Synthetics' own range |
| A timeout under 15 s or longer than the rate | AWS: cold start needs 15 s; the API refuses a timeout longer than the frequency |
| Memory that is not 960-3008 in steps of 64; more than 2 retries | The API's range |
| A Lambda-reserved environment key (`AWS_REGION`, `_HANDLER`, …); environment over 4 KB | Lambda refuses them |
| A deprecated runtime (`syn-nodejs-puppeteer-7.0` and older, `syn-python-selenium-5.1` and older); a generated kind on a runtime before `syn-nodejs-puppeteer-13.1`; `script.file` on a non-Puppeteer runtime | Deprecated runtimes cannot create canaries; the scripts load `@aws/synthetics-puppeteer`; the module packages the Puppeteer layout only |
| An artifact bucket name with dots; a prefix without a trailing `/`; retention outside 1-455 days | Synthetics refuses dotted bucket names and that range |
| A log key outside the Region it is listed for; a canary Region without a key once `logs.kms_key_arns` is set; keys with `logs.managed = false` | CloudWatch Logs uses only a key in the log group's Region; an unlisted Region would be silently unencrypted |
| An alarm severity with no topic in `alarm_topic_arns` | The alarm would notify nobody |
| More than 10 canaries with `group = true` | A group holds at most 10 |

### Advisory checks

Warnings that do not block the plan. HCP Terraform health assessments
re-evaluate them. Name a check in `acknowledged_checks` to accept it; the
decision is listed in `output.governance.acknowledged_checks`.

| Check | Warns when |
|---|---|
| `failures_reach_someone` | `alarm_topic_arns` is empty, or a canary has `alarm_severity = ""` |
| `artifacts_use_a_customer_key` | Artifacts use SSE-S3, not `artifacts.kms_key_arn` |
| `log_retention_is_bounded` | `logs.managed = false`: Lambda's log groups never expire |
| `no_secrets_in_canary_config` | An environment key or request header looks like a secret (`*TOKEN*`, `Authorization`, …; `*_ARN`, `*_ID`, `*_NAME` keys are fine) |
| `targets_use_https` | A canary calls an `http://` URL |
| `script_code_is_versioned` | A `script` from S3 has no `s3_version`: a new upload under the same key is never deployed |
| `canaries_are_started` | A canary has `start = false` |

## Behaviour: what each canary catches

All generated scripts are a few dozen lines, readable in `templates/`, and
carry their configuration as a JSON literal. Every URL in a run is checked
even when an earlier one fails; any failed step fails the run. Each step
publishes its own `SuccessPercent` and `Duration` with a `StepName`
dimension, so a dashboard shows which URL or remote failed.

| Kind | Does | Catches, for a micro-frontend site |
|---|---|---|
| `heartbeat` | Loads each URL in headless Chromium; fails on a status outside `expected_statuses` or a load slower than `max_load_ms` | The site or a client-side route (`/orders/42`) returning 403/404/5xx; a page that got slow. Point it at routes as well as `/` to prove SPA routing still returns the shell |
| `mfe` | Loads `shell_url` until the network is idle, waits for `shell_selector` to be visible, fails on console errors, uncaught exceptions and failed requests; then fetches every `remote_entries` URL and requires 200 with a JavaScript content type (`application/json` for a `.json` manifest) | A remote that fails to load or throws inside the shell even though the shell itself renders; a release whose `remoteEntry.js` is missing (403 from S3) or comes back as HTML (an SPA fallback turning a missing script into 200 `text/html`); a manifest served as the wrong type |
| `api` | Sends each request (method, headers, body) and fails on a status outside `expected_statuses` or a body without `body_contains` | The backend for frontend or API the micro-frontends call; a health endpoint that answers 200 with `"status":"degraded"` |
| `script` | Your code: `script.file` (one CommonJS `.js` file, packaged by the module) or a zip in S3 for any runtime | Journeys: sign-in, search, checkout. Read credentials from Secrets Manager at run time (`secret_arns` grants the read; see [examples/complete](examples/complete)) |

Console errors are matched against `ignored_console_errors` as JavaScript
regular expressions over `console: <text>`, `uncaught: <message>` and
`request failed: <url>`; validation checks them with Terraform's RE2 syntax,
so keep to the common subset. A beacon cancelled by navigation counts as a
failed request: ignore its URL.

| Alarm | Fires when | Severity |
|---|---|---|
| `synthetics-<canary>-success` | The average `SuccessPercent` is below `alarm_success_percent` (90) in `datapoints_to_alarm` of `evaluation_periods` periods. A rate canary that stops reporting counts as breaching: a stopped or broken canary looks like that | `alarm_severity` (`high`) |
| `synthetics-<canary>-duration` | The average run `Duration` exceeds `duration_alarm_ms` | `duration_alarm_severity` (`warning`) |

The alarm period is the longer of `alarm_evaluation.period_seconds` and the
canary's rate, so an hourly canary is judged hourly. Both alarms notify on
ALARM and OK, and carry a `Severity` tag.

## Behaviour to know about

- **Code is rebuilt and redeployed when it changes.** The zip's path carries
  the canary name, Region and a hash of the script, because the provider
  re-reads `zip_file` only when the path changes. `archive_file` builds it
  during the apply, under `.terraform/synthetics/`.
- **Every update restarts the schedule.** The provider stops the canary,
  updates it and starts it again; AWS runs an edited canary at once.
- **Log groups exist only after the canary.** The group name contains the
  function's random ID, so the module creates it from `engine_arn` after the
  canary, and the role may not create it: the log of a run that starts before
  the group exists is lost. Set `logs.managed = false` to let Lambda create
  the group instead (kept forever).
- **Artifacts are not deleted by Synthetics.** Its retention periods govern
  run records; the bucket's lifecycle rule (or yours, from
  `artifact_bucket_requirements`) deletes the objects.
- **Nothing in a generated script is secret.** URLs, headers and bodies are in
  the zip, the plan and state. Reports leave request and response headers and
  bodies out, as AWS's default.
- **Alarms live in each canary's Region.** Canaries publish metrics where
  they run; give topics in that Region.
- **Key contracts name the roles,** which exist after the first apply. Until
  the key owner adds the statement, the roles' own policy carries the
  artifact key grant, which is enough while the key policy delegates to IAM.

### What replaces what

| Change | Effect |
|---|---|
| `name`, a canary key, a canary's `region` | Replaces the canary (new Lambda function, run history starts again), its role, log group (its logs are deleted) and alarms |
| `artifacts.bucket_name` empty ↔ set, or `name` | Replaces or removes the module's bucket; with artifacts in it, destroy fails unless `force_destroy` |
| Anything else on a canary: schedule, runtime, code, timeout, memory, environment, VPC, artifacts | In place; the canary is stopped, updated and started again |

## Examples

| Example | Shows |
|---|---|
| [examples/basic](examples/basic) | One heartbeat canary with an alarm |
| [examples/complete](examples/complete) | Every input: each kind, a VPC canary, another Region, customer keys, a journey reading Secrets Manager, a Playwright zip from S3 |
| [examples/mfe-observability](examples/mfe-observability) | Canaries for a site served by `modules/cloudfront`: the shell and its remotes, and client-side routes |

## Most-used inputs

The registry's Inputs tab is the reference; this is the short list.

| Input | Default | What it does |
|---|---|---|
| `name` | — | Prefix of every name |
| `canaries` | — | The checks, keyed by name: `kind` and its fields, schedule, runtime, alarms |
| `canaries.*.schedule` | `rate(5 minutes)` | How often, and so what it costs |
| `canaries.*.alarm_severity` | `high` | Which topic hears about failures; `""` for none |
| `alarm_topic_arns` | `{}` | Severity => SNS topic; empty means no alarms |
| `alarm_evaluation` | 300 s, 2 of 2, breaching | How the alarms judge |
| `runtime_version` | `syn-nodejs-puppeteer-19.0` | Runtime for canaries without their own |
| `artifacts` | module bucket, SSE-S3, 7/31 days | Bucket, prefix, key, retention |
| `logs` | managed, 30 days | Log group retention and per-Region keys |
| `group` | `true` | One Synthetics group for the set |
| `role_permissions_boundary_arn` | `""` | Boundary for the canary roles |
| `tags` | `{}` | Tags on every resource |

## Contract outputs

What other teams act on. Each is null when `create = false`.

| Output | For |
|---|---|
| `canaries` | Dashboards and runbooks: name, ARN, Region, role, artifact location, log group, alarm names |
| `artifact_bucket_requirements` | The owner of `artifacts.bucket_name`: bucket policy statements in `modules/s3`'s `policy_statements` shape, the lifecycle prefixes and expiry, the encryption mode |
| `kms_key_policy_requirements` | Key owners, in contract v2: the canary roles on the artifact key (through S3 only), CloudWatch Logs on each Region's log key |
| `network_contract` | VPC owners, per VPC canary: the CloudWatch interface and S3 gateway endpoints, the HTTPS destinations, DNS |
| `deployer_requirements` | The HCP Terraform apply role: canaries, their Lambda functions and layers, roles, log groups, alarms, the bucket |
| `governance` | Change reviews and tests: kinds, Regions, runtimes, billed runs a month, alarms, encryption, retention |
| `verify_commands` | CloudShell: each canary's state and its last runs with failure reasons |

## Limits

- **Never applied against real AWS** in this repository: plans are tested
  against mocked providers, and the generated scripts are run only against a
  local stand-in for the Synthetics library (`node --check`, plus each
  failure mode against a test server). Not checked against AWS in particular:
  that the scripts behave the same inside the Synthetics runtime; that
  `engine_arn` always names the function whose log group Lambda writes, and
  keeps the same function across updates; that CreateCanary accepts a role
  without `logs:CreateLogGroup` (AWS lists it as required); that the S3 key
  prefix and per-canary IAM scope match where Synthetics writes; an artifact
  bucket in another Region than a canary; group associations for canaries in
  other Regions; whether alarms can notify a topic in another Region; that
  `deployer_requirements` is complete; that `@aws-sdk/client-secrets-manager`
  is available to the example journey.
- **The archive is built in the apply.** A canary replaced without a code
  change (outside a name or Region change, for example `-replace`) needs its
  zip on the apply worker; HCP Terraform's apply starts from a fresh worker,
  so replace the `archive_file` as well.
- **Not offered:** multilocation canaries (`AddReplicaLocations`), multiple
  browsers, visual monitoring, dry runs, environment-variable encryption with
  a customer key, Python and Java packaging by the module (give a zip in S3),
  per-step alarms, Synthetics' blueprint types.
- **The deprecation list is a snapshot.** A runtime AWS deprecates later
  passes validation and fails at apply.

## Versioning and support

Semantic versioning, tags `synthetics-vX.Y.Z`. Breaking: removed or renamed
inputs and outputs, new required inputs, changed defaults, an update that
becomes a replacement, an address change, a raised Terraform or provider
floor. A deprecated input keeps working, with a warning in its description,
for at least one minor release before a major removes it. While at 0.x, a
minor release may break and says so under **BREAKING** in the changelog.
`moved` blocks are never deleted, so a workspace can skip versions.
Supported: Terraform 1.9 to latest; `hashicorp/aws` 6.57.1 to the newest 6.x;
`hashicorp/archive` 2.7.1 to the newest 2.x.
[CHANGELOG.md](CHANGELOG.md), [COSTS.md](COSTS.md).
