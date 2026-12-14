# Groups are global and may hold canaries from any Region, at most 10 each.
# https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Groups.html
resource "aws_synthetics_group" "this" {
  count = local.create && var.group ? 1 : 0

  name = var.name
  tags = local.common_tags

  lifecycle {
    precondition {
      condition     = length(local.canaries) <= 10
      error_message = "A Synthetics group holds at most 10 canaries and this call has ${length(local.canaries)}. Set group = false, or split the canaries across module calls."
    }
  }
}

resource "aws_synthetics_group_association" "this" {
  for_each = local.create && var.group ? local.canaries : {}

  group_name = aws_synthetics_group.this[0].name
  canary_arn = aws_synthetics_canary.this[each.key].arn
}
