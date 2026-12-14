# Route 53 publishes health check and hosted zone metrics only in us-east-1.
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/monitoring-cloudwatch.html

resource "aws_cloudwatch_metric_alarm" "health_check" {
  for_each = local.health_check_alarms

  region              = local.metrics_region
  alarm_name          = "${local.prefix}route53-health-${each.key}"
  alarm_description   = "Route 53 health check ${each.key} reports the endpoint unhealthy."
  namespace           = "AWS/Route53"
  metric_name         = "HealthCheckStatus"
  dimensions          = { HealthCheckId = local.health_check_ids[each.key] }
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 1
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = var.alarm_actions
  ok_actions          = var.alarm_actions

  tags = local.common_tags
}

# AWS recommends alarms on both metrics for every signing zone.
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec.html
resource "aws_cloudwatch_metric_alarm" "dnssec" {
  for_each = local.dnssec_alarms

  region              = local.metrics_region
  alarm_name          = "${local.prefix}route53-${each.value.zone}-${each.value.metric}"
  alarm_description   = "${each.value.metric} for the DNSSEC-signed zone ${local.zone_names[each.value.zone]}: resolve it before resolvers stop trusting the zone."
  namespace           = "AWS/Route53"
  metric_name         = each.value.metric
  dimensions          = { HostedZoneId = aws_route53_zone.public[each.value.zone].zone_id }
  statistic           = "Sum"
  period              = 3600
  evaluation_periods  = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_actions
  ok_actions          = var.alarm_actions

  tags = local.common_tags
}
