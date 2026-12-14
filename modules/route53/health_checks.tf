# Calculated checks are a second resource so that their children can name
# checks of the first by key.

locals {
  endpoint_checks   = local.create ? { for k, h in var.health_checks : k => h if h.type != "CALCULATED" } : {}
  calculated_checks = local.create ? { for k, h in var.health_checks : k => h if h.type == "CALCULATED" } : {}
}

resource "aws_route53_health_check" "this" {
  for_each = local.endpoint_checks

  type               = each.value.type
  fqdn               = each.value.fqdn != "" ? each.value.fqdn : null
  ip_address         = each.value.ip_address != "" ? each.value.ip_address : null
  port               = each.value.port > 0 ? each.value.port : null
  resource_path      = each.value.resource_path != "" ? each.value.resource_path : null
  search_string      = each.value.search_string != "" ? each.value.search_string : null
  request_interval   = each.value.type == "CLOUDWATCH_METRIC" ? null : each.value.request_interval
  failure_threshold  = each.value.type == "CLOUDWATCH_METRIC" ? null : each.value.failure_threshold
  measure_latency    = each.value.measure_latency
  invert_healthcheck = each.value.invert
  disabled           = each.value.disabled
  enable_sni         = each.value.enable_sni
  regions            = length(each.value.regions) > 0 ? each.value.regions : null

  cloudwatch_alarm_name           = each.value.cloudwatch_alarm_name != "" ? each.value.cloudwatch_alarm_name : null
  cloudwatch_alarm_region         = each.value.cloudwatch_alarm_region != "" ? each.value.cloudwatch_alarm_region : null
  insufficient_data_health_status = each.value.insufficient_data_health_status != "" ? each.value.insufficient_data_health_status : null

  # The console and CloudWatch show a health check by its Name tag.
  tags = merge(var.tags, each.value.tags, local.module_tags, { Name = "${local.prefix}${each.key}" })
}

resource "aws_route53_health_check" "calculated" {
  for_each = local.calculated_checks

  type                   = "CALCULATED"
  child_healthchecks     = [for c in each.value.children : lookup({ for k, h in aws_route53_health_check.this : k => h.id }, c, c)]
  child_health_threshold = each.value.child_health_threshold
  invert_healthcheck     = each.value.invert
  disabled               = each.value.disabled

  tags = merge(var.tags, each.value.tags, local.module_tags, { Name = "${local.prefix}${each.key}" })
}
