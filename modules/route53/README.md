# terraform-aws-route53

Amazon Route 53 hosted zones and the records in them, for a regulated
estate. Public and private zones from one `zones` map; records with every
routing policy, written into the right zone by name; ACM validation records
from [`modules/acm`](../acm) and alias records from
[`modules/cloudfront`](../cloudfront) as they are; delegation of subzones
with NS and DS records; DNSSEC signing on your KMS key; query logs in
us-east-1 with bounded retention; health checks and the alarms on them —
all from a workspace in any Region, with no second provider.

Resolver endpoints, forwarding rules and Resolver query logging (what a VPC
asks) are [`modules/route53-resolver`](../route53-resolver)'s.

**Stage:** 0.1.0, unreleased. Never applied against real AWS (Limits).

```hcl
module "dns" {
  source  = "app.terraform.io/<org>/route53/aws"
  version = "~> 0.1"

  zones = {
    shop = { name = "shop.example.com" }
  }

  records = {
    www = { name = "www.shop.example.com", type = "CNAME", records = ["shop.example.com"] }
  }
}
```

Composing with the sibling modules is one line each:

```hcl
module "dns" {
  source  = "app.terraform.io/<org>/route53/aws"
  version = "~> 0.1"

  existing_zones         = { "example.com" = var.zone_id }          # the map modules/acm takes too
  records                = module.cdn.alias_records                 # modules/cloudfront
  acm_validation_records = module.certificate.validation_records    # modules/acm, possibly another account's
}
```

Hand `parent_zone_requirements` to whoever owns the parent zone or the
registrar, `kms_key_policy_requirements` to the key owners (or into
[`modules/kms`](../kms)), `vpc_association_requirements` to the accounts
whose VPCs share a private zone, and `deployer_requirements` to whoever owns
the apply role. Re-export them as root outputs, or read them with
`tfe_outputs`.

## Requirements

| Component | Supported | What a workspace must do |
|---|---|---|
| Terraform | `>= 1.9.0` | Set the workspace's Terraform version to 1.9 or later |
| `hashicorp/aws` | `>= 6.57.1, < 7.0.0` | Commit the `.terraform.lock.hcl`; `terraform init -upgrade` if it pins anything older. The log groups and alarms use the per-resource `region` argument of 6.x to land in us-east-1; Route 53 resources are global and have none |
| Provider Region | Any | Query logs, their resource policy and the alarms go to us-east-1 regardless |
| KMS keys (optional) | DNSSEC: asymmetric `ECC_NIST_P256`, `SIGN_VERIFY`, in us-east-1. Query logs: symmetric, in us-east-1 | Their policies must allow `output.kms_key_policy_requirements` before the apply |
| Parent zone | Publishes NS (and DS when signing) for each public zone | `output.parent_zone_requirements`, or `parent` when the parent is in this workspace |

Zone names, VPC IDs, record names and keys decide which resources exist.
Values only known after apply (an ALB's DNS name, a distribution's zone ID,
ACM's record names) are fine inside a record; they never decide its key.

## What the module refuses

These fail at plan, with a message naming the field.

| Refused | Because |
|---|---|
| A zone name or record name that is not a domain name; a wildcard zone | Route 53 rejects it at apply |
| `additional_vpcs` or `cross_account_vpcs` on a zone without `vpc` | Without `vpc` the zone is public, and only private zones have VPC associations |
| `delegation_set_id`, `parent` or `key_signing_keys` on a private zone | DNSSEC signing is for public hosted zones only ([DNSSEC](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec.html)); delegation sets and NS delegation are public too |
| A third KSK; two KSKs on one KMS key; a KSK name outside 3-128 letters, digits, `_` | [CreateKeySigningKey](https://docs.aws.amazon.com/Route53/latest/APIReference/API_CreateKeySigningKey.html) limits |
| A DNSSEC key that is not a key ARN in us-east-1 | Route 53 signs only with a customer managed key in US East (N. Virginia) ([key requirements](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec-cmk-requirements.html)) |
| Signing with every KSK inactive | Nothing to sign with |
| A `parent` that is not a public zone here or in `existing_zones`, or whose domain the zone is not under | The NS records would go nowhere useful |
| A record with both or neither of `alias` and `records`; `ttl` on an alias; two routing policies; `set_identifier` without a routing policy or the reverse; weight, failover, bias out of range; a type Route 53 does not have | The provider's schema rejects most of these at plan as well (provider source at v6.57.1), but names an attribute, not the record key; a weight above 255 and a `set_identifier` without a routing policy only Route 53 rejects, at apply |
| A record's `zone` or `health_check` that names nothing | The record would go to the wrong place or fail |
| A record, or an ACM validation record, that matches **no zone** by name with `zone_id` empty, or **two zones of the same name** (split horizon) | It would otherwise land silently in the wrong zone — the provider appends a zone's name to any name that does not end in it (`expandRecordName`, provider source at v6.57.1) |
| Health checks: an unknown type; an endpoint check without an endpoint; TCP without a port; `search_string` on a type that does not match strings; `request_interval` other than 10/30; fewer than three regions; a calculated check without children, or with a child that is unknown or itself calculated; a metric check without its alarm | The API would reject it, or the check would never go healthy |
| A query log key outside us-east-1; a retention CloudWatch does not offer | The log groups are in us-east-1 |

### Advisory checks

Five `check` blocks warn without refusing. Each is silenced by naming it in
`acknowledged_checks`, and the decision is then listed in `output.governance`.
All are silent when `create = false`.

| Check | Warns when |
|---|---|
| `public_zones_log_queries` | a public zone has `query_logging = false`: nothing records what was asked of it |
| `public_zones_are_dnssec_signed` | a public zone is not signing: a validating resolver cannot tell its answers from forged ones |
| `failures_are_alarmed` | there are health checks or signing zones and `alarm_actions` is empty |
| `zones_keep_their_records` | a zone has `force_destroy`: destroying or replacing it deletes every record, including other workspaces' |
| `query_log_retention_is_bounded` | `query_logging.retention_days = 0` |

## Which zone a record goes into

Every record, and every ACM validation record, is placed by static inputs at
plan, in this order:

1. `zone`, when the record sets it: a key of `zones`, a name in `existing_zones`, or a hosted zone ID. A relative name (`www`, `""` for the apex) needs it.
2. The zone of `zones` or `existing_zones` whose name is the **longest suffix** of the record's name: `www.shop.example.com` goes to `shop.example.com` before `example.com`. ACM validation records consider public zones only.
3. `zone_id`, an existing zone whose name the module does not know. It is not checked against the name; prefer `existing_zones`.

`output.governance.records` and `.acm_validation` show the decision for each
key. `modules/cloudfront`'s `alias_records` (keys `<alias>/A`, `<alias>/AAAA`)
and `modules/acm`'s `validation_records` are accepted unchanged.

## Behaviour to know about

**Public and private zones are separate resources.** A zone's name, and
whether it is public, are fixed: changing either replaces the zone, and the
plan shows it. With `force_destroy = false` (the default) the replacement
fails while the zone holds records.

**A private zone keeps the VPC it was created with.** Route 53 creates a
private zone with exactly one VPC; the module ignores later changes to
`vpc` so that associations made by `additional_vpcs` and by other accounts
are not removed on the next apply (the provider reads every association back
into the zone). Add VPCs in `additional_vpcs`; to drop the first, disassociate
it outside Terraform.

**Cross-account VPCs take two accounts.** This module authorizes;
the VPC's owner associates, with the command or resource in
`vpc_association_requirements`. AWS recommends deleting the authorization
afterwards — remove the entry; the association stays
([procedure](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-associate-vpcs-different-accounts.html)).

**Query logs land in us-east-1.** Route 53 publishes them only there, from
the zone's own account, into a log group the account's CloudWatch Logs
resource policy lets `route53.amazonaws.com` write
([CreateQueryLoggingConfig](https://docs.aws.amazon.com/Route53/latest/APIReference/API_CreateQueryLoggingConfig.html)).
The module creates `/aws/route53/<zone name>` per public zone and one policy
naming exactly those groups, for this account's zones. An account has at most
10 such policies per Region: with many workspaces, write one account-wide
policy elsewhere and set `query_logging.resource_policy = false`
(`output.query_logging_resource_policy` says what it must allow). Private
zones log through Resolver query logging instead.

**DNSSEC is a chain you finish outside.** Route 53 signs once a KSK is active
and `dnssec_signing` is on; the zone is only validated once its parent
publishes the DS record, which `parent` writes for a parent in this workspace
and `parent_zone_requirements.ds` lists for anyone else. Before turning signing
off, remove the DS record and wait out its TTL, in a separate apply; a
resolver that still has the DS will reject the unsigned zone. Rotate a KSK by
adding a second (`active = false`), publishing its DS, activating it, then
removing the first; a KSK's KMS key cannot be changed in place (the provider
updates only its status). Signing caps every record's TTL at one week.
AWS recommends alarms on `DNSSECInternalFailure` and
`DNSSECKeySigningKeysNeedingAction`; `alarm_actions` creates them.

**ACM validation records stay.** ACM re-checks them at every renewal. They
are written with a TTL of 300 seconds and `allow_overwrite`, so a record ACM
already shares (a wildcard and its apex, a name in two certificates) is taken
over rather than failing.

**One zone map for both modules.** `existing_zones` names match without case
or a trailing dot, as in [`modules/acm`](../acm)'s `existing_zones`, so the
same map can be passed to both.

**Alarms notify every topic in `alarm_actions`**, on ALARM and on OK. Query
log groups use the customer key in `query_logging.kms_key_arn` when one is set,
and CloudWatch Logs' own encryption otherwise; `output.governance.query_log_key`
says which.

**Health checks.** A calculated check names its children by key. Metrics and
alarms are in us-east-1, namespace `AWS/Route53`, dimension `HealthCheckId`.

## Examples

| Example | Shows |
|---|---|
| [`basic`](examples/basic) | One public zone, two records, default query logging |
| [`complete`](examples/complete) | Every input: signed zone and delegated subzone with a rotation KSK, a private zone shared across VPCs and accounts, every routing policy, health checks with alarms, ACM validation, existing zones |
| [`../cloudfront/examples/mfe`](../cloudfront/examples/mfe) | `records = module.cdn.alias_records` beside the certificate, WAF and bucket |
| [`../acm/examples/cross-account`](../acm/examples/cross-account) | `acm_validation_records` from another account's certificates |

## Most-used inputs

The registry's Inputs tab is the reference; descriptions in `variables.tf`
are written to be read there.

| Name | Default | Notes |
|---|---|---|
| `zones` | `{}` | The zones to create; `vpc` makes one private |
| `records` | `{}` | Records, placed by name (see above) |
| `existing_zones` | `{}` | Zones owned elsewhere that records may go into, name => ID |
| `zone_id` | `""` | Fallback zone for names no zone matches |
| `acm_validation_records` | `[]` | `modules/acm`'s `validation_records`, unchanged |
| `health_checks` | `{}` | Endpoint, string-match, TCP, metric and calculated checks |
| `query_logging` | 30 days, no key, policy written here | Settings for every logged public zone |
| `alarm_actions` | `[]` | SNS topics for the alarms on health checks and DNSSEC failures, in us-east-1 |
| `default_ttl` | `300` | TTL of records that set none |
| `delegation_ttl` | `3600` | TTL of the NS and DS records the module writes into a parent zone |
| `name_prefix` | `""` | Keeps health check, alarm and policy names apart between workspaces of one account |
| `tags`, `acknowledged_checks` | `{}`, `[]` | Tags on zones, health checks, log groups, alarms; checks you accept |

## Contract outputs

| Output | For |
|---|---|
| `zones` | `id`, `arn`, `name`, `name_servers` per key |
| `records`, `acm_validation`, `health_checks` | What was written where: fqdn and zone per record, IDs per check |
| `parent_zone_requirements` | NS records (and DS when signing) the parent zone's owner or registrar must publish |
| `vpc_association_requirements` | The CLI command and Terraform resource another account runs to associate its VPC |
| `query_logging_resource_policy` | The CloudWatch Logs policy Route 53 needs, written here or by the account |
| `kms_key_policy_requirements` | Contract v2: `dnssec-route53.amazonaws.com` on DNSSEC keys (conditioned on `aws:SourceAccount` and the account's `hostedzone/*`, since zone IDs do not exist before the apply), and CloudWatch Logs on the log key |
| `deployer_requirements` | The apply role's identity policy, by feature |
| `dnssec`, `query_log_groups` | KSK status, key tags and DS records; the log groups |
| `governance` | The posture as data: zones (private, logged, signing, delegated, VPCs), where each record went, retention, acknowledged checks |
| `verify_commands` | Read-only CloudShell checks: `aws route53` and `dig` for delegation and DNSSEC, log tail, health check status |

## Limits

- **Never applied against real AWS in this repository.** Plans are tested
  against a mocked provider; not checked against AWS in particular: that
  query logging accepts a resource policy scoped to exact log groups and zone
  ARNs (AWS's example uses `/aws/route53/*`); that the CreateGrant statement
  needs no `aws:SourceArn` (AWS's example shows the conditions on the signing
  statement); which KMS permissions the apply role itself needs to create a
  KSK (`deployer_requirements.dnssec_keys`); that the provider's `ds_record`
  is in the form a parent zone takes as a DS value; that the DNSSEC alarms'
  one-hour period sees metrics published every four hours; alarms acting on
  an SNS topic outside us-east-1.
- **Query log price.** Whether Route 53 query logs bill at the custom-log or
  vended-log rate is not checked; COSTS.md uses the custom-log rate.
- **Not offered:** traffic policies, CIDR collections (bring `collection_id`),
  reusable delegation sets (bring `delegation_set_id`), Route 53 Profiles,
  accelerated recovery, Advanced Hosted Zones, record-set protections, health
  checks of type `RECOVERY_CONTROL` and of private endpoints.
- **One validation record per domain.** The same domain validated from two
  accounts has two different CNAMEs; this module writes the first.
- The 6.57.1 provider floor was checked against provider source at that tag;
  the schema used for validation here is 6.74.0.

## Versioning and support

Semantic versioning, tags `route53-vX.Y.Z`. Breaking: removed or renamed
inputs and outputs, new required inputs, changed defaults, an update that
becomes a replacement, an address change, a raised Terraform or provider
floor. A deprecated input keeps working, with a warning in its description,
for at least one minor release before a major removes it. `moved` blocks are
never deleted, so a workspace can skip versions. Supported: Terraform 1.9 to
latest; `hashicorp/aws` 6.57.1 to the newest 6.x. [CHANGELOG.md](CHANGELOG.md),
[COSTS.md](COSTS.md).
