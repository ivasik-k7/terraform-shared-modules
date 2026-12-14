# Error rates divide by PageViewCount, so the threshold holds whatever the traffic or sample rate.
resource "aws_cloudwatch_metric_alarm" "this" {
  for_each = local.alarms

  region            = local.region
  alarm_name        = "rum-${var.name}-${each.key}"
  alarm_description = "[${each.value.config.severity}] ${each.value.what} App monitor ${var.name}."

  comparison_operator = each.value.comparison
  threshold           = each.value.config.threshold
  evaluation_periods  = var.alarms.evaluation_periods
  datapoints_to_alarm = var.alarms.datapoints_to_alarm
  treat_missing_data  = each.value.missing

  metric_query {
    id          = "m1"
    return_data = !each.value.per_page_view

    metric {
      namespace   = "AWS/RUM"
      metric_name = each.value.metric
      dimensions  = { application_name = aws_rum_app_monitor.this[0].name }
      period      = var.alarms.period_seconds
      stat        = each.value.statistic
    }
  }

  dynamic "metric_query" {
    for_each = each.value.per_page_view ? ["m2"] : []
    content {
      id          = "m2"
      return_data = false

      metric {
        namespace   = "AWS/RUM"
        metric_name = "PageViewCount"
        dimensions  = { application_name = aws_rum_app_monitor.this[0].name }
        period      = var.alarms.period_seconds
        stat        = "Sum"
      }
    }
  }

  dynamic "metric_query" {
    for_each = each.value.per_page_view ? ["e1"] : []
    content {
      id          = "e1"
      expression  = "m1 / m2"
      label       = "${each.value.metric} per page view"
      return_data = true
    }
  }

  alarm_actions = [var.alarm_topic_arns[each.value.config.severity]]
  ok_actions    = [var.alarm_topic_arns[each.value.config.severity]]

  tags = merge(var.tags, { Severity = each.value.config.severity }, local.module_tags)
}
