resource "aws_cloudfront_monitoring_subscription" "this" {
  count = local.create && var.additional_metrics ? 1 : 0

  distribution_id = aws_cloudfront_distribution.this[0].id

  monitoring_subscription {
    realtime_metrics_subscription_config {
      realtime_metrics_subscription_status = "Enabled"
    }
  }
}

# CloudFront metrics exist only in us-east-1, with Region = Global.
# https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/programming-cloudwatch-metrics.html
resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.create ? local.alarms : {}

  region            = local.global_region
  alarm_name        = "cloudfront-${var.name}-${each.key}"
  alarm_description = "${each.value.what} Distribution ${var.name}."

  namespace           = "AWS/CloudFront"
  metric_name         = each.value.metric
  dimensions          = { DistributionId = aws_cloudfront_distribution.this[0].id, Region = "Global" }
  statistic           = each.value.statistic
  extended_statistic  = each.value.percentile
  period              = var.alarms.period_seconds
  evaluation_periods  = var.alarms.evaluation_periods
  datapoints_to_alarm = var.alarms.datapoints_to_alarm
  comparison_operator = "GreaterThanThreshold"
  threshold           = each.value.threshold
  # No traffic is not an outage.
  treat_missing_data = "notBreaching"

  alarm_actions = var.alarms.actions
  ok_actions    = var.alarms.actions

  tags = local.common_tags

  lifecycle {
    precondition {
      # OriginLatency is published only with additional metrics turned on; without them the alarm never fires.
      condition     = each.value.metric == "OriginLatency" ? var.additional_metrics : true
      error_message = "alarms.origin_latency_p90_ms needs additional_metrics = true: CloudFront publishes OriginLatency only with additional metrics turned on."
    }
  }
}
