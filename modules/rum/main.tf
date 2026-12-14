resource "aws_rum_app_monitor" "this" {
  count = local.create ? 1 : 0

  region         = local.region
  name           = var.name
  domain_list    = var.domains
  cw_log_enabled = var.cw_log_enabled

  app_monitor_configuration {
    session_sample_rate = var.session_sample_rate
    telemetries         = var.telemetries
    allow_cookies       = var.allow_cookies
    enable_xray         = var.enable_xray
    favorite_pages      = var.pages.favorite
    included_pages      = length(var.pages.included) > 0 ? var.pages.included : null
    excluded_pages      = length(var.pages.excluded) > 0 ? var.pages.excluded : null
    identity_pool_id    = local.identity_pool_id
    guest_role_arn      = local.guest_role_arn
  }

  custom_events {
    status = var.custom_events ? "ENABLED" : "DISABLED"
  }

  tags = local.common_tags

  lifecycle {
    precondition {
      # An app monitor takes identity pools from its own Region only.
      # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM-get-started-authorization.html
      condition     = local.mode == "existing_identity_pool" ? startswith(var.authorization.identity_pool_id, "${local.region}:") : true
      error_message = "authorization.identity_pool_id (${var.authorization.identity_pool_id}) is not in the app monitor's Region ${local.region}: RUM uses identity pools from the same Region only. Use a pool in ${local.region}, or set region to the pool's Region."
    }
  }
}

# Extended metrics need this destination; their definitions are emitted as data.
resource "aws_rum_metrics_destination" "cloudwatch" {
  count = local.extended_metrics_on ? 1 : 0

  region           = local.region
  app_monitor_name = aws_rum_app_monitor.this[0].name
  destination      = "CloudWatch"
}
