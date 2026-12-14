# Changelog

All notable changes to this module. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Released as tags `synthetics-vX.Y.Z`.

## [0.1.0] - unreleased

### Added

- CloudWatch Synthetics canaries keyed by name, of four kinds: `heartbeat`
  (pages in a headless browser, status and load-time budget), `mfe` (the
  shell renders without console errors or failed requests, and every remote
  entry answers 200 with a JavaScript or JSON content type), `api` (HTTP
  requests with expected statuses and body text) and `script` (a `.js` file
  the module packages, or a zip in S3 for any runtime).
- Generated scripts in `templates/`, rendered with the canary's configuration
  and zipped by `archive_file` during the apply; the zip path carries a
  content hash so a script change reaches the canary.
- A least-privilege role per canary (artifact prefix, its own log groups,
  CloudWatchSynthetics metrics; ENIs, X-Ray and Secrets Manager only when
  used), with an optional permissions boundary.
- Artifacts in a private, TLS-only, encrypted bucket that expires them, or in
  your bucket with `artifact_bucket_requirements`; SSE-KMS with a customer key.
- Log groups per canary with bounded retention and per-Region customer keys.
- Success and duration alarms per canary, routed by severity to
  `alarm_topic_arns` (keel-signals' `topic_arns`).
- A Synthetics group, VPC canaries with `network_contract`, a canary Region
  per canary, `kms_key_policy_requirements` (contract v2),
  `deployer_requirements`, `governance` and `verify_commands`.
- Requires `hashicorp/aws` `>= 6.57.1, < 7.0.0` (the per-resource `region`
  argument) and `hashicorp/archive` `>= 2.7.1, < 3.0.0` (the `archive_file`
  resource with `source` blocks).
