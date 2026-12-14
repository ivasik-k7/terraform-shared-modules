# The log group and its resource policy must be in us-east-1, in the zone's account.
# https://docs.aws.amazon.com/Route53/latest/APIReference/API_CreateQueryLoggingConfig.html

resource "aws_cloudwatch_log_group" "query" {
  for_each = local.logged_zones

  region            = local.metrics_region
  name              = local.query_log_group_names[each.key]
  retention_in_days = var.query_logging.retention_days
  kms_key_id        = var.query_logging.kms_key_arn != "" ? var.query_logging.kms_key_arn : null

  tags = merge(var.tags, each.value.tags, local.module_tags)
}

resource "aws_cloudwatch_log_resource_policy" "query" {
  count = local.create_query_log_policy ? 1 : 0

  region          = local.metrics_region
  policy_name     = local.query_log_policy_name
  policy_document = local.query_log_policy

  lifecycle {
    # A new name (the logged zones changed) is written before the old policy goes.
    create_before_destroy = true
  }
}

resource "aws_route53_query_log" "this" {
  for_each = local.logged_zones

  zone_id                  = aws_route53_zone.public[each.key].zone_id
  cloudwatch_log_group_arn = aws_cloudwatch_log_group.query[each.key].arn

  # Route 53 checks the resource policy when the configuration is created.
  depends_on = [aws_cloudwatch_log_resource_policy.query]
}
