# Count-gated on create; locals coalesce the results so ARN strings still build.

data "aws_partition" "current" {
  count = local.create ? 1 : 0
}

data "aws_region" "current" {
  count = local.create ? 1 : 0
}

data "aws_caller_identity" "current" {
  count = local.create ? 1 : 0
}

# Read only to refuse a private zone: ACM resolves the validation CNAME in
# public DNS, so a record in a private zone never validates.
data "aws_route53_zone" "validation" {
  for_each = local.create ? local.existing_zones : {}

  zone_id = each.value
}
