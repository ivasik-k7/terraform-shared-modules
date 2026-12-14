# Public and private zones are separate resources: Route 53 cannot turn one
# into the other, so the change shows in the plan as a replacement.

resource "aws_route53_zone" "public" {
  for_each = local.public_zones

  name              = each.value.name
  comment           = each.value.comment != "" ? each.value.comment : null
  delegation_set_id = each.value.delegation_set_id != "" ? each.value.delegation_set_id : null
  force_destroy     = each.value.force_destroy

  tags = merge(var.tags, each.value.tags, local.module_tags)
}

resource "aws_route53_zone" "private" {
  for_each = local.private_zones

  name          = each.value.name
  comment       = each.value.comment != "" ? each.value.comment : null
  force_destroy = each.value.force_destroy

  vpc {
    vpc_id     = each.value.vpc.vpc_id
    vpc_region = each.value.vpc.region != "" ? each.value.vpc.region : null
  }

  tags = merge(var.tags, each.value.tags, local.module_tags)

  lifecycle {
    # vpc reads back every association, other resources' and accounts' included.
    # https://registry.terraform.io/providers/hashicorp/aws/6.57.1/docs/resources/route53_zone
    ignore_changes = [vpc]
  }
}

resource "aws_route53_zone_association" "this" {
  for_each = local.additional_vpcs

  zone_id    = aws_route53_zone.private[each.value.zone].zone_id
  vpc_id     = each.value.vpc_id
  vpc_region = each.value.region != "" ? each.value.region : null
}

# The VPC's owner completes the association from its account.
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/hosted-zone-private-associate-vpcs-different-accounts.html
resource "aws_route53_vpc_association_authorization" "this" {
  for_each = local.cross_account_vpcs

  zone_id    = aws_route53_zone.private[each.value.zone].zone_id
  vpc_id     = each.value.vpc_id
  vpc_region = each.value.region != "" ? each.value.region : null
}
