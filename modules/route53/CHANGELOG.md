# Changelog

All notable changes to this module. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Released as tags `route53-vX.Y.Z`.

## [0.1.0] - unreleased

The first release. The directory held empty placeholder files before; no
caller's plan can change.

### Added

- `zones`: public and private hosted zones from one map. Private zones with
  their first VPC, further VPCs of this account (`additional_vpcs`), and
  authorizations for other accounts' VPCs (`cross_account_vpcs`).
  `force_destroy` off by default; `delegation_set_id`.
- `records`: every record type and routing policy the provider has (weighted,
  failover, latency, geolocation, geoproximity, IP-based, multivalue), alias
  records, health checks by key. Each record goes into the zone named by
  `zone`, else the zone with the longest matching name among `zones` and
  `existing_zones`, else `zone_id`. Accepts `modules/cloudfront`'s
  `alias_records` unchanged.
- `acm_validation_records`: `modules/acm`'s `validation_records` unchanged,
  written once per domain into the matching public zone with
  `allow_overwrite` and a fixed TTL of 300 seconds.
- `existing_zones` names match without case or a trailing dot; modules/acm's
  `existing_zones` takes the same map.
- `parent`: NS records, and DS records once signing, written into a parent
  zone of this workspace or of `existing_zones`.
- DNSSEC: up to two key-signing keys per public zone on customer managed
  keys in us-east-1, signing on or off.
- Query logging for public zones, on by default: a log group per zone in
  us-east-1 with 30-day retention and an optional customer key, and a
  CloudWatch Logs resource policy scoped to those groups and this account's
  zones, through the per-resource `region` argument.
- `health_checks`: endpoint, string-match, TCP, CloudWatch-metric and
  calculated checks, named by key.
- `alarm_actions`: up to five SNS topics, notified on ALARM and on OK by
  alarms in us-east-1 on every health check and on `DNSSECInternalFailure` and
  `DNSSECKeySigningKeysNeedingAction` per signing zone.
- Contract outputs: `parent_zone_requirements`, `vpc_association_requirements`,
  `query_logging_resource_policy`, `kms_key_policy_requirements` (contract
  v2), `deployer_requirements`, `governance`, `verify_commands`.
- Five advisory checks and `acknowledged_checks`.
- `hashicorp/aws` `>= 6.57.1, < 7.0.0`: the per-resource `region` argument
  needs 6.x, and 6.57.1 is the floor the repository's other 6.x modules share.
