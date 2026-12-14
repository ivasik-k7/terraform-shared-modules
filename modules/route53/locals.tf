locals {
  create = var.create

  module_tags = {
    "ManagedBy" = "Terraform"
    "Module"    = "route53"
  }
  common_tags = merge(var.tags, local.module_tags)

  partition  = coalesce(one(data.aws_partition.current[*].partition), "aws")
  account_id = coalesce(one(data.aws_caller_identity.current[*].account_id), "000000000000")

  acknowledged = toset(var.acknowledged_checks)

  prefix = var.name_prefix == "" ? "" : "${var.name_prefix}-"

  # Route 53 publishes query logs and its metrics only in us-east-1.
  # https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/monitoring-hosted-zones-with-cloudwatch.html
  metrics_region = "us-east-1"

  zones         = local.create ? var.zones : {}
  public_zones  = { for k, z in local.zones : k => z if z.vpc == null }
  private_zones = { for k, z in local.zones : k => z if z.vpc != null }
  zone_names    = { for k, z in var.zones : k => lower(trimsuffix(z.name, ".")) }

  existing_zones = { for n, id in var.existing_zones : lower(trimsuffix(n, ".")) => id }

  # Every zone a name can be matched to: ref => { name, public }.
  zone_candidates = merge(
    { for k, z in var.zones : "zone:${k}" => { name = local.zone_names[k], public = z.vpc == null } },
    { for n in keys(local.existing_zones) : "existing:${n}" => { name = n, public = true } },
  )
  zone_ids = merge(
    { for k, z in aws_route53_zone.public : "zone:${k}" => z.zone_id },
    { for k, z in aws_route53_zone.private : "zone:${k}" => z.zone_id },
    { for n, id in local.existing_zones : "existing:${n}" => id },
  )
  zone_arn_prefix = "arn:${local.partition}:route53:::hostedzone/"

  # Records: the zone each one goes into, decided from static inputs only.

  record_names = { for k, r in var.records : k => lower(trimsuffix(r.name, ".")) }
  record_matches = { for k, n in local.record_names : k => [
    for ref, c in local.zone_candidates : ref if n == c.name || endswith(n, ".${c.name}")
  ] }
  record_longest = { for k, refs in local.record_matches : k => max(concat([0], [for ref in refs : length(local.zone_candidates[ref].name)])...) }
  record_best = { for k, refs in local.record_matches : k => [
    for ref in refs : ref if length(local.zone_candidates[ref].name) == local.record_longest[k]
  ] }
  record_zone_ref = { for k, r in var.records : k => (
    r.zone != "" ? (
      contains(keys(var.zones), r.zone) ? "zone:${r.zone}" : (
        contains(keys(local.existing_zones), lower(trimsuffix(r.zone, "."))) ? "existing:${lower(trimsuffix(r.zone, "."))}" : "id:${r.zone}"
      )
      ) : (
      length(local.record_best[k]) == 1 ? local.record_best[k][0] : (
        length(local.record_best[k]) > 1 ? "ambiguous" : (var.zone_id != "" ? "id:${var.zone_id}" : "none")
      )
    )
  ) }
  record_zone_id = { for k, ref in local.record_zone_ref : k => (
    startswith(ref, "id:") ? trimprefix(ref, "id:") : lookup(local.zone_ids, ref, "unresolved")
  ) }

  health_check_ids = merge(
    { for k, h in aws_route53_health_check.this : k => h.id },
    { for k, h in aws_route53_health_check.calculated : k => h.id },
  )

  records = local.create ? var.records : {}

  # ACM validation records: keyed by domain, the one field known at plan.

  acm_grouped = { for r in var.acm_validation_records : lower(trimsuffix(r.domain, ".")) => r... }
  # One account gives a domain one CNAME, so duplicates from several
  # certificates are the same record.
  acm_records = local.create ? { for d, rs in local.acm_grouped : d => rs[0] } : {}
  acm_ttl     = 300

  public_candidates = { for ref, c in local.zone_candidates : ref => c if c.public }
  acm_matches = { for d in keys(local.acm_grouped) : d => [
    for ref, c in local.public_candidates : ref if d == c.name || endswith(d, ".${c.name}")
  ] }
  acm_longest = { for d, refs in local.acm_matches : d => max(concat([0], [for ref in refs : length(local.zone_candidates[ref].name)])...) }
  acm_best = { for d, refs in local.acm_matches : d => [
    for ref in refs : ref if length(local.zone_candidates[ref].name) == local.acm_longest[d]
  ] }
  acm_zone_ref = { for d, best in local.acm_best : d => (
    length(best) == 1 ? best[0] : (length(best) > 1 ? "ambiguous" : (var.zone_id != "" ? "id:${var.zone_id}" : "none"))
  ) }
  acm_zone_id = { for d, ref in local.acm_zone_ref : d => (
    startswith(ref, "id:") ? trimprefix(ref, "id:") : lookup(local.zone_ids, ref, "unresolved")
  ) }

  # VPC associations, delegation, DNSSEC.

  additional_vpcs = merge([for k, z in local.private_zones : {
    for v, a in z.additional_vpcs : "${k}/${v}" => merge(a, { zone = k })
  }]...)
  cross_account_vpcs = merge([for k, z in local.private_zones : {
    for v, a in z.cross_account_vpcs : "${k}/${v}" => merge(a, { zone = k })
  }]...)

  delegated_zones = { for k, z in local.public_zones : k => z if z.parent != "" }
  parent_zone_id = { for k, z in local.delegated_zones : k => (
    contains(keys(var.zones), z.parent) ? local.zone_ids["zone:${z.parent}"] : local.existing_zones[lower(trimsuffix(z.parent, "."))]
  ) }

  key_signing_keys = merge([for k, z in local.public_zones : {
    for n, s in z.key_signing_keys : "${k}/${n}" => merge(s, { zone = k, name = n })
  }]...)
  dnssec_zones  = { for k, z in local.public_zones : k => z if length(z.key_signing_keys) > 0 }
  signing_zones = { for k, z in local.dnssec_zones : k => z if z.dnssec_signing }
  ds_zones      = { for k, z in local.signing_zones : k => z if z.parent != "" }
  dnssec_keys   = sort(distinct([for s in values(local.key_signing_keys) : s.kms_key_arn]))

  # Query logging, in us-east-1.

  logged_zones          = { for k, z in local.public_zones : k => z if z.query_logging }
  query_log_group_names = { for k in keys(local.logged_zones) : k => "/aws/route53/${local.zone_names[k]}" }
  query_log_group_arns = { for k, n in local.query_log_group_names : k => (
    "arn:${local.partition}:logs:${local.metrics_region}:${local.account_id}:log-group:${n}"
  ) }
  query_log_policy_name = var.query_logging.resource_policy_name != "" ? var.query_logging.resource_policy_name : (
    var.name_prefix != "" ? "${var.name_prefix}-route53-query-logging" : "route53-query-logging-${substr(sha1(join(",", sort(values(local.query_log_group_names)))), 0, 8)}"
  )
  create_query_log_policy = length(local.logged_zones) > 0 ? var.query_logging.resource_policy : false

  # aws:SourceArn and aws:SourceAccount guard against the confused deputy.
  # https://docs.aws.amazon.com/Route53/latest/APIReference/API_CreateQueryLoggingConfig.html
  query_log_policy = length(local.logged_zones) == 0 ? null : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "Route53QueryLogging"
      Effect    = "Allow"
      Principal = { Service = "route53.amazonaws.com" }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource  = [for k in sort(keys(local.logged_zones)) : "${local.query_log_group_arns[k]}:*"]
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account_id }
        ArnLike      = { "aws:SourceArn" = [for k in sort(keys(local.logged_zones)) : "${local.zone_arn_prefix}${aws_route53_zone.public[k].zone_id}"] }
      }
    }]
  })

  # Alarms, in us-east-1.

  alarms_on            = length(var.alarm_actions) > 0
  health_check_alarms  = local.alarms_on && local.create ? var.health_checks : {}
  dnssec_alarm_metrics = ["DNSSECInternalFailure", "DNSSECKeySigningKeysNeedingAction"]
  dnssec_alarms = local.alarms_on ? merge([for k in keys(local.signing_zones) : {
    for m in local.dnssec_alarm_metrics : "${k}/${m}" => { zone = k, metric = m }
  }]...) : {}
}
