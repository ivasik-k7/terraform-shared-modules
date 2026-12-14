# terraform-aws-cloudfront

One CloudFront distribution for single-page apps and micro-frontends: private
S3 origins behind origin access control, custom and VPC origins, ordered
behaviors with cache and security header presets, client-side routing that
does not turn a missing asset into HTML, release routing through a key value
store, standard logging v2, alarms, and the contracts every other party needs:
the bucket and key owners, the DNS owner, and each micro-frontend's pipeline.

```hcl
module "cdn" {
  source  = "app.terraform.io/<org>/cloudfront/aws"
  version = "~> 0.1"

  name    = "shop"
  origins = { site = { type = "s3", bucket_name = "shop-frontends" } }
  behaviors = {
    shell = { path_pattern = "*", target_origin = "site", spa_index = "index.html" }
  }

  aliases         = ["www.example.com"]
  certificate_arn = module.acm.certificates["site"].arn # us-east-1
  web_acl_arn     = module.waf.web_acl_arn              # CLOUDFRONT scope
}
```

`name`, `origins` and `behaviors` are required; `behaviors` needs exactly one
entry with `path_pattern = "*"`. With nothing else set the distribution serves
HTTPS only (HTTP is redirected), TLS 1.2 at least with a custom certificate,
HTTP/2 and 3, IPv6, from the `PriceClass_100` edge locations, adds security
headers to every response, and logs every request to a log group in us-east-1
kept 30 days.

## Requirements

| | |
|---|---|
| Terraform | `>= 1.9.0` (HCP Terraform workspace: Terraform version setting) |
| `hashicorp/aws` | `>= 6.57.1, < 7.0.0`. The per-resource `region` argument (6.0) puts the log delivery, log group and alarms in us-east-1 whatever the provider's Region, so no provider alias is passed in |
| The certificate | ACM, in us-east-1, issued, covering every alias (`modules/acm` with `for_cloudfront = true`) |
| The bucket owner | The statement in `origin_bucket_policy_requirements` (`modules/s3`: `cloudfront_distribution_arns`); object ownership *Bucket owner enforced* |
| The deployer | `deployer_requirements.iam_policy`, besides managing the module's resources |

## What it refuses at plan

Each would fail at apply, or succeed and do the wrong thing.

| Refused | Why |
|---|---|
| A certificate outside us-east-1; a web ACL that is not CLOUDFRONT scope (`...:wafv2:us-east-1:...:global/webacl/...`) | CloudFront uses no other; the apply would fail after the plan looked fine |
| Aliases without a certificate; with `certificate_domains`, an alias the certificate does not cover (`*.example.com` covers one level, not the apex) | CloudFront refuses an alternate domain name its certificate does not cover |
| A viewer security policy below TLS 1.2 | Not offered; the default certificate's TLSv1 is reported by a check instead |
| No default behavior, two, or a duplicate `path_pattern` (a leading `/` does not count) or `order` | The second identical pattern never matches; equal orders make precedence depend on key names |
| A behavior targeting an origin or group that does not exist; a group member that is not an origin; a secret header for a missing origin | The API rejects it after the other resources exist |
| Method sets other than the three CloudFront accepts; caching `OPTIONS` without allowing it | Same |
| An unknown cache, origin request or response headers policy name | A typo would otherwise reach the API as a policy ID |
| `spa_index` or `release_key` on a pattern that is not `/prefix/*`; `entry_points` without a `release_key`; a `release_key` without `spa_index` or `entry_points`; the router plus your own viewer-request function | The router works on a prefix and routes only the index and entry points; CloudFront runs one function per event type |
| A release version that is not one path segment (`..`, `a/b`); a seed for a key no behavior reads | The router ignores such values; a stray seed is dead configuration |
| The `security_cors` preset without `cors_allowed_origins`; `*` as an allowed origin | No origin would be allowed; `*` is not a preset |
| An S3 origin without a bucket name, a custom or VPC origin without a host name, a VPC origin without its ID, an `origin_path` ending in `/`, timeouts outside CloudFront's ranges | CloudFront's own rules |
| A log bucket name with dots, a log group key outside us-east-1, Parquet to CloudWatch Logs | Vended log delivery accepts `[\w-]` names only; the log group is in us-east-1; Parquet is S3 only |
| An OriginLatency alarm without `additional_metrics` | The metric would never exist and the alarm would never fire |
| A router function over 10 KB | CloudFront Functions' size limit |

### Advisory checks

Warnings that do not block the plan. HCP Terraform health assessments
re-evaluate them. Name a check in `acknowledged_checks` to accept it; the
decision is listed in `output.governance.acknowledged_checks`.

| Check | Warns when |
|---|---|
| `web_acl_is_attached` | No `web_acl_arn`: requests reach the cache and origins unfiltered, with no rate limit |
| `access_logging_is_on` | `logging.destination = "none"` |
| `log_retention_is_bounded` | Access logs in CloudWatch Logs with `retention_days = 0`: kept, and billed, forever |
| `default_behavior_sets_security_headers` | The default behavior has no response headers policy |
| `viewer_tls_floor_is_enforced` | No `certificate_arn`: with the `*.cloudfront.net` certificate CloudFront uses the TLSv1 policy |
| `viewers_use_https` | A behavior with `viewer_protocol_policy = "allow-all"` |
| `custom_origins_use_https` | A custom origin reachable over plain HTTP (`http-only`, `match-viewer`) |

## Micro-frontends: routing, caching and releases

### Why a router and not custom error responses

The usual SPA recipe maps 403 and 404 to `/index.html` with status 200 for the
whole distribution. With micro-frontends that breaks the thing you most need
to see: a missing chunk (`/catalog/chunk.81a2.js` after a bad release) comes
back as HTML with 200, the browser fails to parse it as JavaScript, the error
is cached, and no 4xx ever shows in the metrics. It also applies to every
origin, including APIs.

This module never sets custom error responses. A behavior with `spa_index`
runs a small CloudFront function (`cloudfront-js-2.0`, viewer request) that
rewrites only paths whose last segment has no extension (`/orders/42`) to that
behavior's index. A missing asset keeps its URI, reaches S3, and fails as 403
(S3 answers 403 rather than 404 when the reader may not list the bucket, as
CloudFront may not here). The 4xx alarm then sees a bad release.

A path whose last segment contains a dot (`/users/jane.doe`) is treated as an
asset. Route such paths differently, or keep dots out of client-side routes.

### Release routing

A behavior with `release_key` reads that key from a key value store the module
creates. The router serves the index and each of `entry_points`
(`remoteEntry.js`, `mf-manifest.json`) from `<prefix><version>/`; every other
path is passed through, so chunks are addressed by their versioned URL:

| Viewer asks for | Served from |
|---|---|
| `/catalog/remoteEntry.js` | `/catalog/v12/remoteEntry.js` |
| `/catalog/v12/chunk.81a2.js` | unchanged |
| `/orders/42` (shell, `spa_index`) | `/v7/index.html` |
| `/index.html` (shell, `spa_index`) | `/v7/index.html` |

Build each micro-frontend with the public path `<prefix><version>/`, upload it
under that folder, then write the version to the key: one `update-keys` call,
no distribution deployment, no invalidation (every version has its own cache
keys). Rollback is the same call with the previous version, and browsers
holding an old entry point still find its chunks. A key value store update
reaches the edge asynchronously, so a release is not visible everywhere at the
same instant. [examples/mfe](examples/mfe) shows the commands.

Terraform creates each key once from `release_versions` and then ignores its
value (`ignore_changes`), so a release never appears as drift and an apply
never rolls one back. A key missing from the store makes the router serve the
unversioned path. A value that is not a single path segment is ignored the
same way, so a bad write cannot point a prefix at another folder.

### Cache presets

The module creates only the presets a behavior names (custom cache policies
are limited to 20 per account). None puts cookies, headers or query strings in
the cache key; all cache gzip and Brotli variants.

| Preset | Edge TTL: min / default / max | For |
|---|---|---|
| `origin_controlled` (default) | 0 / 0 / 1 year | Mixed content: each object's `Cache-Control` decides; no header, no caching |
| `immutable` | 0 / 1 year / 1 year | Paths that hold only content-hashed files |
| `entry_point` | 0 / 0 / 60 s | `index.html`, `remoteEntry.js` and manifests served without release routing |

AWS managed policies are accepted by name (`CachingDisabled`,
`CachingOptimized`, ...) and resolved to the IDs AWS documents; any other
policy by ID. Browsers cache by the `Cache-Control` the object carries, so
upload hashed files with `public, max-age=31536000, immutable` and entry
points with `no-cache`.

### Response headers

`security` (the default on every behavior) sends HSTS (two years,
`includeSubDomains`; `preload` only on request), `X-Content-Type-Options:
nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy:
strict-origin-when-cross-origin`, and your `Content-Security-Policy`, all
overriding the origin. `security_cors` adds CORS for `cors_allowed_origins`
(GET, HEAD, OPTIONS, no credentials): put it on a remote's behavior when the
shell loads it from another origin.

## Behaviour to know about

- **Logs, metrics and alarms live in us-east-1.** CloudFront accepts vended
  log delivery calls and publishes metrics only there. The module creates the
  log group, delivery and alarms there through the `region` argument; read
  the logs and alarms in us-east-1. An S3 log bucket may be in any Region.
- **One delivery source per distribution.** CloudFront allows one; a second
  module or a console change on the same distribution fails.
- **The log bucket's policy needs the statement.** AWS appends it itself when
  the deployer may change the bucket policy, but a policy Terraform manages
  elsewhere removes it again on its next apply. Add
  `log_bucket_policy_requirements` to that policy.
- **Origin secrets are in state.** `origin_custom_headers` is sensitive, so
  plans hide it, but state holds it in plain text.
- **Contracts that name the distribution are known after the first apply.**
  The bucket and key statements condition on the distribution ARN, which
  CloudFront assigns. Apply once, then hand them over; until the bucket
  policy exists, the distribution answers 403.
- **A pipeline allowed to release can release every micro-frontend.** The key
  value store has no per-key IAM condition, so `deployment_policy` scopes S3
  writes per prefix but not key updates.

### What replaces what

| Change | Effect |
|---|---|
| `name` | Replaces the router function, the key value store (its keys are re-seeded from `release_versions`, not from what CI last wrote), the log group (its logs are deleted) and the log delivery; the distribution is updated in place. The function and store are created before the old ones are deleted |
| `logging.output_format`, `logging.destination`, `logging.bucket_arn`, `logging.prefix` | A new delivery destination and delivery; a gap in logging while they are replaced |
| Everything else, including origins, behaviors, policies, certificate and aliases | In place; CloudFront deploys it to the edge (`wait_for_deployment`) |

## Examples

| Example | Shows |
|---|---|
| [examples/basic](examples/basic) | The smallest useful call: an SPA from one bucket |
| [examples/complete](examples/complete) | Every input: shell and remote, API, VPC origin, failover, WAF, S3 logs, alarms |
| [examples/mfe](examples/mfe) | A shell and two remotes in one bucket with release routing, composed with `acm`, `wafv2`, `s3` and `route53` |

## Most-used inputs

The registry's Inputs tab is the reference; this is the short list.

| Input | Default | What it does |
|---|---|---|
| `name` | — | Names the function, store, policies and log delivery |
| `origins` | — | `s3` (bucket behind OAC), `custom` (HTTPS host), `vpc` |
| `behaviors` | — | The default (`*`) and ordered behaviors, with presets and routing |
| `release_versions` | `{}` | First value of each release key; CI owns it afterwards |
| `aliases` | `[]` | Alternate domain names |
| `certificate_arn` | `""` | ACM certificate in us-east-1 |
| `certificate_domains` | `[]` | The certificate's names, to refuse an uncovered alias at plan |
| `web_acl_arn` | `""` | CLOUDFRONT-scope WAFv2 web ACL |
| `origin_custom_headers` | `{}` | Secret headers per origin (sensitive) |
| `security_headers` | HSTS 2 years, DENY | The security presets; your CSP |
| `cors_allowed_origins` | `[]` | Origins allowed by `security_cors` |
| `price_class` | `PriceClass_100` | Edge locations, and the price per GB |
| `logging` | CloudWatch, 30 days | Standard logging v2 destination and retention |
| `alarms` | off | 5xx, 4xx and origin latency alarms |
| `retain_on_delete` | `false` | Disable instead of delete on destroy |

## Contract outputs

What other teams act on. Each is null when `create = false`.

| Output | For |
|---|---|
| `distribution` | `{ id, arn, domain_name, hosted_zone_id }`: `arn` goes to `modules/s3`'s `cloudfront_distribution_arns` |
| `alias_records` | The DNS owner: `"<alias>/A"` and `"<alias>/AAAA"` => `{ name, type, alias = { name, zone_id, evaluate_target_health } }`, for `modules/route53`'s `records` |
| `deployment_policy` | Each micro-frontend's pipeline: its IAM policy (its prefix, invalidation, its release key), bucket, prefix and invalidation path |
| `origin_bucket_policy_requirements` | Owners of origin buckets not managed by `modules/s3`: the read statement, per bucket |
| `log_bucket_policy_requirements` | The log bucket owner: the delivery statement |
| `kms_key_policy_requirements` | Key owners, in contract v2: SSE-KMS origins, the log group key, the log bucket key |
| `deployer_requirements` | The HCP Terraform workspace role: vended log delivery and key seeding |
| `governance` | Change reviews and tests: TLS, WAF, logging, presets, routing, alarms, acknowledged checks |
| `verify_commands` | CloudShell: the deployed configuration, headers, an SPA route versus a missing asset, the release keys, log delivery |

## Limits

- **Never applied against real AWS** in this repository: plans are tested
  against a mocked provider. Not checked against AWS in particular: that the
  router behaves at the edge as it does under Node.js; how long a key value
  store update takes to reach the edge; that a VPC origin, an origin group with
  403 in its failover codes, and a log group with a customer key work as
  configured here; that vended log delivery succeeds when the deployer may not
  change the destination's resource policy and the statement is already there;
  whether the alarms can notify an SNS topic outside us-east-1; which IAM
  actions attaching a WAF web ACL needs beyond managing the distribution.
- **Price class membership** (which countries each class includes) is on the
  CloudFront pricing page, not in this module or [COSTS.md](COSTS.md).
- **Not offered:** continuous deployment (staging distributions), Lambda@Edge,
  legacy (v1) S3 logging, real-time logs, Firehose as a log destination,
  signed URLs and cookies (key groups), field-level encryption, viewer mTLS,
  Anycast static IPs, the flat-rate pricing plans, multi-tenant distributions,
  and a CORS preset with credentials or extra headers (use your own response
  headers policy by ID).
- **One distribution per call.** Several share nothing but what you pass in;
  each creates its own presets, which count against the per-account policy
  quotas.
- **The S3 origin endpoint is built, not read.** A bucket name the module is
  given is trusted to exist in `bucket_region`.

## Versioning and support

Semantic versioning, tags `cloudfront-vX.Y.Z`. Breaking: removed or renamed
inputs and outputs, new required inputs, changed defaults, an update that
becomes a replacement, an address change, a raised Terraform or provider
floor. A deprecated input keeps working, with a warning in its description,
for at least one minor release before a major removes it. While at 0.x, a
minor release may break and says so under **BREAKING** in the changelog.
`moved` blocks are never deleted, so a workspace can skip versions.
Supported: Terraform 1.9 to latest; `hashicorp/aws` 6.57.1 to the newest 6.x.
[CHANGELOG.md](CHANGELOG.md), [COSTS.md](COSTS.md).
