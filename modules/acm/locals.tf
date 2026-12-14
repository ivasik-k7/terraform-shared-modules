locals {
  create = var.create

  # Module keys last, so a caller's tags cannot override them.
  module_tags = {
    "ManagedBy" = "Terraform"
    "Module"    = "acm"
  }

  # Placeholders so ARN expressions still evaluate when create = false.
  partition  = coalesce(one(data.aws_partition.current[*].partition), "aws")
  region     = coalesce(one(data.aws_region.current[*].region), "us-east-1")
  account_id = coalesce(one(data.aws_caller_identity.current[*].account_id), "000000000000")

  acknowledged = toset(var.acknowledged_checks)

  certificates = local.create ? var.certificates : {}

  certificate_regions = { for k, c in local.certificates : k => c.region != "" ? c.region : (c.for_cloudfront ? "us-east-1" : local.region) }

  # Every name, the subject first. ACM puts the subject in the SAN extension
  # too, so requesting it there keeps the set equal to what ACM returns.
  certificate_names = { for k, c in local.certificates : k => distinct(concat([c.domain_name], c.subject_alternative_names)) }

  public_keys  = [for k in sort(keys(local.certificates)) : k if local.certificates[k].certificate_authority_arn == ""]
  private_keys = [for k in sort(keys(local.certificates)) : k if local.certificates[k].certificate_authority_arn != ""]

  # One validation CNAME per domain and account: *.example.com shares example.com's.
  # https://docs.aws.amazon.com/acm/latest/userguide/dns-validation.html
  certificate_validation_domains = { for k in local.public_keys : k => sort(distinct([for n in local.certificate_names[k] : trimprefix(n, "*.")])) }
  validation_domains             = sort(distinct(flatten(values(local.certificate_validation_domains))))

  # The first certificate, in key order, that asks for each domain; its
  # domain_validation_options carry the record.
  validation_domain_owner = { for d in local.validation_domains : d => [for k in local.public_keys : k if contains(local.certificate_validation_domains[k], d)][0] }

  # Normalised like modules/route53's existing_zones, so one map serves both.
  existing_zone_ids = { for n, id in var.existing_zones : lower(trimsuffix(n, ".")) => id... }
  existing_zones    = { for n, ids in local.existing_zone_ids : n => ids[0] }

  # The zone with the longest domain that is a suffix of the name; "" for none.
  validation_zone = { for d in local.validation_domains : d => try(split(" ", reverse(sort([
    for z in keys(local.existing_zones) : format("%03d %s", length(z), z) if d == z || endswith(d, ".${z}")
  ]))[0])[1], "") }

  validate_in_module    = length(var.existing_zones) > 0
  validation_record_ttl = 300
  waits                 = local.validate_in_module ? local.public_keys : []
  records_in_module     = local.validate_in_module ? [for d in local.validation_domains : d if local.validation_zone[d] != ""] : []

  uncovered_domains = { for k in local.waits : k => [for d in local.certificate_validation_domains[k] : d if local.validation_zone[d] == ""] }

  # Keyed by the caller's names, known at plan; only the contents wait for ACM.
  validation_options = { for d in local.validation_domains : d => [
    for o in aws_acm_certificate.this[local.validation_domain_owner[d]].domain_validation_options : o if trimprefix(o.domain_name, "*.") == d
  ] }
  validation_records = { for d in local.validation_domains : d => {
    domain      = d
    certificate = local.validation_domain_owner[d]
    name        = one(distinct([for o in local.validation_options[d] : o.resource_record_name]))
    type        = "CNAME"
    value       = one(distinct([for o in local.validation_options[d] : o.resource_record_value]))
  } }

  wildcard_names = { for k, c in local.certificates : k => [for n in local.certificate_names[k] : n if startswith(n, "*.")] }
}
