# Warnings, not refusals: postures a real configuration may want, but a reviewer
# should see. Each is silent under create = false and once acknowledged.

locals {
  ack_hint = "Acknowledge it with acknowledged_checks if this is intended."
}

check "alarms_notify_someone" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "alarms_notify_someone") ? true : length(var.alarm_topic_arns) > 0)
    error_message = "alarm_topic_arns is empty, so no alarm is created: a release that breaks the site in users' browsers is seen only by whoever opens the RUM console. Set alarm_topic_arns (keel-signals' topic_arns). ${local.ack_hint}"
  }
}

check "cookies_need_consent" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "cookies_need_consent") ? true : !var.allow_cookies)
    error_message = "allow_cookies = true: the web client sets the cwr_s and cwr_u cookies on every sampled visitor. The site's consent banner and privacy notice must cover them before this reaches production. ${local.ack_hint}"
  }
}

check "resource_urls_are_recorded" {
  assert {
    condition     = !local.create ? true : (contains(local.acknowledged, "resource_urls_are_recorded") ? true : !var.record_resource_urls)
    error_message = "record_resource_urls = true: the URL of every resource and API call is stored in RUM for 30 days, including any personal data in paths or query strings. ${local.ack_hint}"
  }
}
