# Only with existing_zones. The records must stay: managed renewal re-checks them.
# https://docs.aws.amazon.com/acm/latest/userguide/dns-renewal-validation.html

resource "aws_route53_record" "validation" {
  for_each = toset(local.records_in_module)

  zone_id = local.existing_zones[local.validation_zone[each.key]]
  name    = local.validation_records[each.key].name
  type    = "CNAME"
  ttl     = local.validation_record_ttl
  records = [local.validation_records[each.key].value]

  # Another certificate, workspace or the console may already have written
  # this record: it is the same for every certificate naming the domain.
  allow_overwrite = true

  lifecycle {
    precondition {
      condition     = try(data.aws_route53_zone.validation[local.validation_zone[each.key]].private_zone, false) != true
      error_message = "existing_zones[\"${local.validation_zone[each.key]}\"] is a private hosted zone. ACM looks up the validation CNAME in public DNS, so ${each.key} would never validate. Use the public zone for the domain."
    }
  }
}

resource "aws_acm_certificate_validation" "this" {
  for_each = toset(local.waits)

  region          = local.certificate_regions[each.key]
  certificate_arn = aws_acm_certificate.this[each.key].arn
  validation_record_fqdns = [
    for d in local.certificate_validation_domains[each.key] : aws_route53_record.validation[d].fqdn if contains(local.records_in_module, d)
  ]

  lifecycle {
    create_before_destroy = true
  }
}
