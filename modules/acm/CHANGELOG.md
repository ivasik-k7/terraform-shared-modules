# Changelog

All notable changes to this module. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Released as tags `acm-vX.Y.Z`.

## [0.1.0] - unreleased

### Added

- `certificates`: public ACM certificates validated by DNS, or private ones
  from AWS Private CA, each in its own Region through the provider's
  per-resource `region` argument (`for_cloudfront` puts one in us-east-1).
  Key algorithm, exportable public certificates and per-certificate tags.
- `existing_zones`: validation in this account's public hosted zones, with the
  module waiting until each certificate is ISSUED before handing out its ARN.
  Names match without case or a trailing dot, as in modules/route53's
  `existing_zones`, so one map serves both. The CNAMEs are written with a
  fixed TTL of 300 seconds.
- Outputs `certificates` (`subject_alternative_names` lists every name, the
  subject first, ready for modules/cloudfront's `certificate_domains`),
  `validation_records` (one per record across
  certificates, for modules/route53's `acm_validation_records`), `governance`,
  `verify_commands` and `deployer_requirements`.
- Refusals at plan: names ACM rejects, key algorithms ACM does not issue, a
  CloudFront certificate outside us-east-1, names no zone covers, a private
  validation zone. Advisory check `private_keys_stay_in_aws`.
- `hashicorp/aws` `>= 6.57.1, < 7.0.0`: the per-resource `region` argument
  needs 6.x, and 6.57.1 is the floor the repository's other 6.x modules share.
