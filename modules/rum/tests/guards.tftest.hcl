# Every validation, precondition and check, with the input that trips it; expect_failures
# names the exact address: var.x, the resource for a precondition, check.x.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2", endpoint = "ec2.eu-west-2.amazonaws.com" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

variables {
  name    = "shop"
  domains = ["shop.example.com"]
  alarm_topic_arns = {
    warning = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high    = "arn:aws:sns:eu-west-2:111122223333:signals-high"
  }
}

run "the_baseline_passes_every_guard" {
  command = plan
}

# Validations

run "a_name_starting_with_a_dot_is_rejected" {
  command = plan

  variables {
    name = ".shop"
  }

  expect_failures = [var.name]
}

run "a_name_with_a_space_is_rejected" {
  command = plan

  variables {
    name = "my shop"
  }

  expect_failures = [var.name]
}

run "no_domain_is_rejected" {
  command = plan

  variables {
    domains = []
  }

  expect_failures = [var.domains]
}

run "six_domains_are_rejected" {
  command = plan

  variables {
    domains = ["a.example.com", "b.example.com", "c.example.com", "d.example.com", "e.example.com", "f.example.com"]
  }

  expect_failures = [var.domains]
}

run "a_domain_with_a_scheme_is_rejected" {
  command = plan

  variables {
    domains = ["https://shop.example.com"]
  }

  expect_failures = [var.domains]
}

run "a_domain_with_a_path_is_rejected" {
  command = plan

  variables {
    domains = ["shop.example.com/app"]
  }

  expect_failures = [var.domains]
}

run "localhost_and_a_wildcard_are_accepted" {
  command = plan

  variables {
    domains = ["localhost", "*.example.com"]
  }
}

run "a_malformed_region_is_rejected" {
  command = plan

  variables {
    region = "London"
  }

  expect_failures = [var.region]
}

run "a_sample_rate_above_one_is_rejected" {
  command = plan

  variables {
    session_sample_rate = 1.5
  }

  expect_failures = [var.session_sample_rate]
}

run "an_unknown_telemetry_is_rejected" {
  command = plan

  variables {
    telemetries = ["errors", "replay"]
  }

  expect_failures = [var.telemetries]
}

run "x_ray_without_http_telemetry_is_rejected" {
  command = plan

  variables {
    enable_xray = true
    telemetries = ["errors", "performance"]
    alarms      = { http_5xx_per_page_view = { threshold = 0 } }
  }

  expect_failures = [var.enable_xray]
}

run "included_and_excluded_pages_together_are_rejected" {
  command = plan

  variables {
    pages = { included = ["https://shop.example.com/a"], excluded = ["https://shop.example.com/b"] }
  }

  expect_failures = [var.pages]
}

run "a_page_filter_without_a_scheme_is_rejected" {
  command = plan

  variables {
    pages = { excluded = ["shop.example.com/account"] }
  }

  expect_failures = [var.pages]
}

run "fifty_one_favourite_pages_are_rejected" {
  command = plan

  variables {
    pages = { favorite = [for i in range(51) : "/p${i}"] }
  }

  expect_failures = [var.pages]
}

run "an_unknown_authorization_mode_is_rejected" {
  command = plan

  variables {
    authorization = { mode = "public" }
  }

  expect_failures = [var.authorization]
}

run "an_existing_pool_mode_without_a_pool_is_rejected" {
  command = plan

  variables {
    authorization = { mode = "existing_identity_pool" }
  }

  expect_failures = [var.authorization]
}

run "a_pool_id_with_the_cognito_mode_is_rejected" {
  command = plan

  variables {
    authorization = { identity_pool_id = "eu-west-2:11111111-2222-3333-4444-555555555555" }
  }

  expect_failures = [var.authorization]
}

run "a_guest_role_with_application_credentials_is_rejected" {
  command = plan

  variables {
    authorization = { mode = "app_credentials", guest_role_arn = "arn:aws:iam::111122223333:role/x" }
  }

  expect_failures = [var.authorization]
}

run "a_guest_role_path_without_slashes_is_rejected" {
  command = plan

  variables {
    guest_role = { path = "rum" }
  }

  expect_failures = [var.guest_role]
}

run "a_boundary_that_is_not_a_policy_arn_is_rejected" {
  command = plan

  variables {
    guest_role = { permissions_boundary_arn = "estate-boundary" }
  }

  expect_failures = [var.guest_role]
}

run "an_unknown_delivery_is_rejected" {
  command = plan

  variables {
    web_client = { delivery = "unpkg" }
  }

  expect_failures = [var.web_client]
}

run "a_cdn_version_that_is_not_a_version_path_is_rejected" {
  command = plan

  variables {
    web_client = { delivery = "cdn", version = "latest" }
  }

  expect_failures = [var.web_client]
}

run "self_hosted_without_a_url_is_rejected" {
  command = plan

  variables {
    web_client = { delivery = "self_hosted" }
  }

  expect_failures = [var.web_client]
}

run "a_url_with_npm_delivery_is_rejected" {
  command = plan

  variables {
    web_client = { url = "/assets/cwr.js" }
  }

  expect_failures = [var.web_client]
}

run "a_plain_http_self_hosted_url_is_rejected" {
  command = plan

  variables {
    web_client = { delivery = "self_hosted", url = "http://static.example.com/cwr.js" }
  }

  expect_failures = [var.web_client]
}

run "an_application_version_with_quotes_is_rejected" {
  command = plan

  variables {
    web_client = { application_version = "1.0'" }
  }

  expect_failures = [var.web_client]
}

run "a_page_id_that_is_not_a_path_is_rejected" {
  command = plan

  variables {
    extended_metrics = { page_ids = ["checkout"] }
  }

  expect_failures = [var.extended_metrics]
}

run "an_unknown_extended_metric_is_rejected" {
  command = plan

  variables {
    extended_metrics = { page_ids = ["/checkout"], metrics = ["SessionCount"] }
  }

  expect_failures = [var.extended_metrics]
}

run "more_definitions_than_a_destination_holds_are_rejected" {
  command = plan

  variables {
    extended_metrics = { page_ids = [for i in range(501) : "/p${i}"] }
  }

  expect_failures = [var.extended_metrics]
}

run "a_topic_key_that_is_not_a_severity_is_rejected" {
  command = plan

  variables {
    alarm_topic_arns = { urgent = "arn:aws:sns:eu-west-2:111122223333:urgent" }
  }

  expect_failures = [var.alarm_topic_arns]
}

run "a_fifo_topic_is_rejected" {
  command = plan

  variables {
    alarm_topic_arns = { warning = "arn:aws:sns:eu-west-2:111122223333:signals.fifo", high = "arn:aws:sns:eu-west-2:111122223333:signals-high" }
  }

  expect_failures = [var.alarm_topic_arns]
}

run "a_negative_threshold_is_rejected" {
  command = plan

  variables {
    alarms = { lcp_p75_ms = { threshold = -1 } }
  }

  expect_failures = [var.alarms]
}

run "datapoints_above_evaluation_periods_are_rejected" {
  command = plan

  variables {
    alarms = { evaluation_periods = 2, datapoints_to_alarm = 3 }
  }

  expect_failures = [var.alarms]
}

run "an_unknown_severity_is_rejected" {
  command = plan

  variables {
    alarms = { lcp_p75_ms = { severity = "urgent" } }
  }

  expect_failures = [var.alarms]
}

run "an_alarm_whose_severity_has_no_topic_is_rejected" {
  command = plan

  variables {
    alarms = { lcp_p75_ms = { severity = "critical" } }
  }

  expect_failures = [var.alarms]
}

run "an_alarm_switched_off_needs_no_topic" {
  command = plan

  variables {
    alarms = { lcp_p75_ms = { threshold = 0, severity = "critical" } }
  }
}

run "an_alarm_on_a_telemetry_not_recorded_is_rejected" {
  command = plan

  variables {
    telemetries = ["errors", "http"]
  }

  expect_failures = [var.alarms]
}

run "an_unknown_acknowledged_check_is_rejected" {
  command = plan

  variables {
    acknowledged_checks = ["no_such_check"]
  }

  expect_failures = [var.acknowledged_checks]
}

# Preconditions

run "an_existing_pool_in_another_region_is_refused" {
  command = plan

  variables {
    authorization = { mode = "existing_identity_pool", identity_pool_id = "us-east-1:11111111-2222-3333-4444-555555555555" }
  }

  expect_failures = [aws_rum_app_monitor.this]
}

run "an_existing_pool_in_the_monitors_region_is_accepted" {
  command = plan

  variables {
    authorization = { mode = "existing_identity_pool", identity_pool_id = "eu-west-2:11111111-2222-3333-4444-555555555555" }
  }
}

# Checks

run "no_alarm_topics_warn" {
  command = plan

  variables {
    alarm_topic_arns = {}
  }

  expect_failures = [check.alarms_notify_someone]
}

run "no_alarm_topics_acknowledged_are_silent" {
  command = plan

  variables {
    alarm_topic_arns    = {}
    acknowledged_checks = ["alarms_notify_someone"]
  }
}

run "cookies_warn" {
  command = plan

  variables {
    allow_cookies = true
  }

  expect_failures = [check.cookies_need_consent]
}

run "cookies_acknowledged_are_silent" {
  command = plan

  variables {
    allow_cookies       = true
    acknowledged_checks = ["cookies_need_consent"]
  }
}

run "recorded_resource_urls_warn" {
  command = plan

  variables {
    record_resource_urls = true
  }

  expect_failures = [check.resource_urls_are_recorded]
}

run "recorded_resource_urls_acknowledged_are_silent" {
  command = plan

  variables {
    record_resource_urls = true
    acknowledged_checks  = ["resource_urls_are_recorded"]
  }
}
