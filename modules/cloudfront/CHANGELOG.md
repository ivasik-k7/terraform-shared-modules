# Changelog

All notable changes to this module. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Released as tags `cloudfront-vX.Y.Z`.

## [0.1.0] - unreleased

### Added

- One CloudFront distribution per call, with S3 origins behind an origin
  access control the module creates (SigV4, always signed), custom origins
  (HTTPS only and TLS 1.2 by default, secret headers as a sensitive input),
  VPC origins created elsewhere, Origin Shield per origin, and origin groups
  for failover.
- Behaviors as a map: exactly one default (`path_pattern = "*"`) and ordered
  behaviors by an explicit `order`, with duplicate patterns and orders refused.
- Cache presets (`origin_controlled`, `immutable`, `entry_point`), security
  and CORS response headers presets, and AWS managed cache, origin request
  and response headers policies by name.
- A `cloudfront-js-2.0` router function for client-side routing that leaves
  asset 404s alone, and release routing through a key value store whose keys
  CI owns after Terraform seeds them. The router serves the index (requested
  directly or through a client-side route) and the listed entry points from
  the active version; a `release_key` with neither is refused.
- Viewer settings: aliases with an ACM certificate in us-east-1 (coverage
  checked at plan when the certificate's names are given), SNI, TLSv1.2_2021
  by default, HTTP/2 and 3, IPv6, price class, geo restriction, a WAFv2 web ACL.
- Standard logging v2 through CloudWatch Logs vended log delivery from
  us-east-1, to a module log group (30 days by default) or a bucket you own.
- Additional metrics and alarms on 5xx, 4xx and p90 origin latency, in
  us-east-1.
- Contract outputs: `distribution`, `alias_records` (for `modules/route53`),
  `deployment_policy` per micro-frontend, `origin_bucket_policy_requirements`,
  `log_bucket_policy_requirements`, `kms_key_policy_requirements` (contract v2),
  `deployer_requirements`, `governance`, `verify_commands`.
- Seven advisory checks: WAF, access logging, log retention, security headers
  on the default behavior, the viewer TLS floor, HTTPS to viewers, HTTPS to
  custom origins.
- Requires `hashicorp/aws` 6.57.1 or later (below 7.0): the per-resource
  `region` argument places the log delivery, log group and alarms in
  us-east-1 without a provider alias.
