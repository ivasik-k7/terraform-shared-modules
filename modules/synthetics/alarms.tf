# Canaries publish in their own Region, namespace CloudWatchSynthetics, dimension CanaryName.
# https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries_metrics.html
resource "aws_cloudwatch_metric_alarm" "success" {
  for_each = local.success_alarms

  region            = local.canary_regions[each.key]
  alarm_name        = "synthetics-${local.canary_names[each.key]}-success"
  alarm_description = "Canary ${local.canary_names[each.key]} (${each.value.kind}) succeeded in fewer than ${each.value.alarm_success_percent}% of its runs. Severity ${each.value.alarm_severity}."

  namespace           = "CloudWatchSynthetics"
  metric_name         = "SuccessPercent"
  dimensions          = { CanaryName = local.canary_names[each.key] }
  statistic           = "Average"
  period              = local.alarm_periods[each.key]
  evaluation_periods  = var.alarm_evaluation.evaluation_periods
  datapoints_to_alarm = var.alarm_evaluation.datapoints_to_alarm
  comparison_operator = "LessThanThreshold"
  threshold           = each.value.alarm_success_percent
  # A canary that stops reporting is broken or stopped; a cron canary is silent between runs.
  treat_missing_data = local.is_cron[each.key] ? "notBreaching" : var.alarm_evaluation.missing_data

  alarm_actions = compact([lookup(var.alarm_topic_arns, each.value.alarm_severity, "")])
  ok_actions    = compact([lookup(var.alarm_topic_arns, each.value.alarm_severity, "")])

  tags = merge(var.tags, each.value.tags, { Severity = each.value.alarm_severity }, local.module_tags)

  lifecycle {
    precondition {
      condition     = contains(keys(var.alarm_topic_arns), each.value.alarm_severity)
      error_message = "canaries.${each.key}.alarm_severity is ${each.value.alarm_severity}, which alarm_topic_arns has no topic for: the alarm would notify nobody. Add the topic, or choose one of ${join(", ", sort(keys(var.alarm_topic_arns)))}."
    }
  }

  depends_on = [aws_synthetics_canary.this]
}

resource "aws_cloudwatch_metric_alarm" "duration" {
  for_each = local.duration_alarms

  region            = local.canary_regions[each.key]
  alarm_name        = "synthetics-${local.canary_names[each.key]}-duration"
  alarm_description = "Canary ${local.canary_names[each.key]} (${each.value.kind}) runs took longer than ${each.value.duration_alarm_ms} ms on average. Severity ${each.value.duration_alarm_severity}."

  namespace           = "CloudWatchSynthetics"
  metric_name         = "Duration"
  dimensions          = { CanaryName = local.canary_names[each.key] }
  statistic           = "Average"
  period              = local.alarm_periods[each.key]
  evaluation_periods  = var.alarm_evaluation.evaluation_periods
  datapoints_to_alarm = var.alarm_evaluation.datapoints_to_alarm
  comparison_operator = "GreaterThanThreshold"
  threshold           = each.value.duration_alarm_ms
  # Missing runs are the success alarm's job.
  treat_missing_data = "notBreaching"

  alarm_actions = compact([lookup(var.alarm_topic_arns, each.value.duration_alarm_severity, "")])
  ok_actions    = compact([lookup(var.alarm_topic_arns, each.value.duration_alarm_severity, "")])

  tags = merge(var.tags, each.value.tags, { Severity = each.value.duration_alarm_severity }, local.module_tags)

  lifecycle {
    precondition {
      condition     = contains(keys(var.alarm_topic_arns), each.value.duration_alarm_severity)
      error_message = "canaries.${each.key}.duration_alarm_severity is ${each.value.duration_alarm_severity}, which alarm_topic_arns has no topic for: the alarm would notify nobody. Add the topic, or choose one of ${join(", ", sort(keys(var.alarm_topic_arns)))}."
    }
  }

  depends_on = [aws_synthetics_canary.this]
}
