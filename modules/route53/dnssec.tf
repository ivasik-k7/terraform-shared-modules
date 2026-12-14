# The KSK is built on a customer managed ECC_NIST_P256 key in us-east-1.
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec-cmk-requirements.html

resource "aws_route53_key_signing_key" "this" {
  for_each = local.key_signing_keys

  hosted_zone_id             = aws_route53_zone.public[each.value.zone].zone_id
  key_management_service_arn = each.value.kms_key_arn
  name                       = each.value.name
  status                     = each.value.active ? "ACTIVE" : "INACTIVE"
}

resource "aws_route53_hosted_zone_dnssec" "this" {
  for_each = local.dnssec_zones

  hosted_zone_id = aws_route53_zone.public[each.key].zone_id
  signing_status = each.value.dnssec_signing ? "SIGNING" : "NOT_SIGNING"

  depends_on = [aws_route53_key_signing_key.this]
}
