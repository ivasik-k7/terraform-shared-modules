# complete

Every input of the module, in one distribution for a shop:

| Path | Origin | What it shows |
|---|---|---|
| `*` (shell) | `shell`: the bucket under `/shell` | SPA routing and release routing on the default behavior |
| `/catalog/*` | `assets` | A remote micro-frontend: release routing of `remoteEntry.js` and `mf-manifest.json`, CORS for the shell's origins |
| `/assets/*` | `assets` | Hashed shared assets under the `immutable` cache preset |
| `/api/*` | `api`: an ALB on the internet | No caching, all methods, the viewer's headers except `Host`, a secret origin header, Origin Shield, a function of your own on viewer responses |
| `/internal/*` | `internal`: a VPC origin shared from another account | A private ALB with no public address |
| `/media/*` | `media`: a failover pair of buckets in two Regions | Origin group failover on 5xx and 403 |

Around it: two aliases on a certificate covering `*.example.com`, TLS 1.2
(`TLSv1.2_2021`), HTTP/2 and 3, IPv6, a WAF web ACL, a country blacklist,
`retain_on_delete`, access logs to an SSE-KMS bucket in Parquet with a
partitioned path, additional metrics and three alarms.

Before the first apply, hand the outputs to their owners:

| Output | Owner |
|---|---|
| `bucket_policy_requirements.origins` | The frontend and media buckets (with `modules/s3`, `cloudfront_distribution_arns` instead) |
| `bucket_policy_requirements.logs` | The log bucket |
| `kms_key_policy_requirements` | The assets key and the log bucket key |
| `deployer_requirements` | The HCP Terraform workspace role |
| `deployment_policy` | Each micro-frontend's CI role |
| `alias_records` | The DNS zone owner (`modules/route53`) |

`api_origin_secret` has no default: read it from a secret store in the
calling workspace. It is kept out of plan output but stored in state.

No advisory check fires, so `acknowledged_checks` is empty.
