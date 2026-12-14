# Every validation, precondition and check, with the input that trips it;
# expect_failures names the exact address (var.x, the resource, check.x).

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

mock_provider "archive" {}

# Passes every check: alarms, a customer key, managed logs, HTTPS, started.
variables {
  name      = "shop"
  canaries  = { home = { kind = "heartbeat", urls = ["https://www.example.com/"] } }
  artifacts = { kms_key_arn = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555" }
  alarm_topic_arns = {
    warning = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high    = "arn:aws:sns:eu-west-2:111122223333:signals-high"
  }
}

run "the_baseline_plans_without_a_warning" {
  command = plan
}

# Validations

run "a_name_with_uppercase_is_rejected" {
  command = plan

  variables {
    name = "Shop"
  }

  expect_failures = [var.name]
}

run "a_name_longer_than_24_characters_is_rejected" {
  command = plan

  variables {
    name = "a-name-that-is-far-too-long"
  }

  expect_failures = [var.name]
}

run "no_canaries_is_rejected" {
  command = plan

  variables {
    canaries = {}
  }

  expect_failures = [var.canaries]
}

run "a_canary_key_with_uppercase_is_rejected" {
  command = plan

  variables {
    canaries = { Home = { kind = "heartbeat", urls = ["https://www.example.com/"] } }
  }

  expect_failures = [var.canaries]
}

run "an_unknown_kind_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "browser", urls = ["https://www.example.com/"] } }
  }

  expect_failures = [var.canaries]
}

run "a_heartbeat_without_urls_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat" } }
  }

  expect_failures = [var.canaries]
}

run "a_field_of_another_kind_is_rejected" {
  command = plan

  variables {
    canaries = { api = { kind = "api", requests = { h = { url = "https://api.example.com/" } }, urls = ["https://www.example.com/"] } }
  }

  expect_failures = [var.canaries]
}

run "an_mfe_without_a_shell_url_is_rejected" {
  command = plan

  variables {
    canaries = { shell = { kind = "mfe", remote_entries = { a = "https://www.example.com/a/remoteEntry.js" } } }
  }

  expect_failures = [var.canaries]
}

run "a_script_with_both_a_file_and_s3_is_rejected" {
  command = plan

  variables {
    canaries = { s = { kind = "script", script = { file = "./tests/fixtures/journey.js", s3_bucket = "b", s3_key = "k", handler = "a.handler" } } }
  }

  expect_failures = [var.canaries]
}

run "a_script_with_neither_a_file_nor_s3_is_rejected" {
  command = plan

  variables {
    canaries = { s = { kind = "script" } }
  }

  expect_failures = [var.canaries]
}

run "a_url_that_is_not_http_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["ftp://www.example.com/"] } }
  }

  expect_failures = [var.canaries]
}

run "a_status_outside_100_599_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], expected_statuses = [700] } }
  }

  expect_failures = [var.canaries]
}

run "an_unknown_method_is_rejected" {
  command = plan

  variables {
    canaries = { api = { kind = "api", requests = { h = { url = "https://api.example.com/", method = "TRACE" } } } }
  }

  expect_failures = [var.canaries]
}

run "a_step_name_with_a_slash_is_rejected" {
  command = plan

  variables {
    canaries = { api = { kind = "api", requests = { "a/b" = { url = "https://api.example.com/" } } } }
  }

  expect_failures = [var.canaries]
}

run "an_invalid_console_error_pattern_is_rejected" {
  command = plan

  variables {
    canaries = { shell = { kind = "mfe", shell_url = "https://www.example.com/", ignored_console_errors = ["("] } }
  }

  expect_failures = [var.canaries]
}

run "a_script_file_that_is_not_js_is_rejected" {
  command = plan

  variables {
    canaries = { s = { kind = "script", script = { file = "./README.md" } } }
  }

  expect_failures = [var.canaries]
}

run "an_s3_script_without_a_handler_is_rejected" {
  command = plan

  variables {
    canaries = { s = { kind = "script", script = { s3_bucket = "b", s3_key = "k.zip", s3_version = "1" } } }
  }

  expect_failures = [var.canaries]
}

run "a_rate_over_an_hour_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], schedule = "rate(90 minutes)" } }
  }

  expect_failures = [var.canaries]
}

run "a_schedule_that_is_not_rate_or_cron_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], schedule = "every 5 minutes" } }
  }

  expect_failures = [var.canaries]
}

run "a_timeout_under_15_seconds_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], timeout_seconds = 10 } }
  }

  expect_failures = [var.canaries]
}

run "a_timeout_longer_than_the_rate_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], schedule = "rate(1 minute)", timeout_seconds = 120 } }
  }

  expect_failures = [var.canaries]
}

run "memory_that_is_not_a_multiple_of_64_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], memory_mb = 1000 } }
  }

  expect_failures = [var.canaries]
}

run "more_than_two_retries_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], retries = 3 } }
  }

  expect_failures = [var.canaries]
}

run "a_reserved_environment_variable_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], environment = { AWS_REGION = "eu-west-1" } } }
  }

  expect_failures = [var.canaries]
}

run "environment_over_4_kb_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], environment = { BIG = format("%5000s", "") } } }
  }

  expect_failures = [var.canaries]
}

run "a_secret_arn_that_is_not_secrets_manager_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], secret_arns = ["arn:aws:ssm:eu-west-2:111122223333:parameter/x"] } }
  }

  expect_failures = [var.canaries]
}

run "subnets_without_security_groups_are_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], vpc_subnet_ids = ["subnet-0123456789abcdef0"] } }
  }

  expect_failures = [var.canaries]
}

run "an_unknown_severity_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], alarm_severity = "urgent" } }
  }

  expect_failures = [var.canaries]
}

run "a_success_threshold_of_zero_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], alarm_success_percent = 0 } }
  }

  expect_failures = [var.canaries]
}

run "a_deprecated_runtime_is_rejected" {
  command = plan

  variables {
    canaries = { s = { kind = "script", runtime_version = "syn-nodejs-puppeteer-7.0", script = { s3_bucket = "b", s3_key = "k.zip", s3_version = "1", handler = "a.handler" } } }
  }

  expect_failures = [var.canaries]
}

run "a_generated_kind_on_playwright_is_rejected" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], runtime_version = "syn-nodejs-playwright-9.0" } }
  }

  expect_failures = [var.canaries]
}

run "a_script_file_on_playwright_is_rejected" {
  command = plan

  variables {
    canaries = { s = { kind = "script", runtime_version = "syn-nodejs-playwright-9.0", script = { file = "./tests/fixtures/journey.js" } } }
  }

  expect_failures = [var.canaries]
}

run "a_puppeteer_runtime_before_13_1_is_rejected" {
  command = plan

  variables {
    runtime_version = "syn-nodejs-puppeteer-13.0"
  }

  expect_failures = [var.runtime_version]
}

run "an_artifact_bucket_with_dots_is_rejected" {
  command = plan

  variables {
    artifacts = { bucket_name = "shop.artifacts" }
  }

  expect_failures = [var.artifacts]
}

run "an_artifact_prefix_without_a_trailing_slash_is_rejected" {
  command = plan

  variables {
    artifacts = { prefix = "canaries" }
  }

  expect_failures = [var.artifacts]
}

run "a_retention_over_455_days_is_rejected" {
  command = plan

  variables {
    artifacts = { failure_retention_days = 500 }
  }

  expect_failures = [var.artifacts]
}

run "an_artifact_key_alias_is_rejected" {
  command = plan

  variables {
    artifacts = { kms_key_arn = "alias/canaries" }
  }

  expect_failures = [var.artifacts]
}

run "a_log_retention_cloudwatch_does_not_offer_is_rejected" {
  command = plan

  variables {
    logs = { retention_days = 2 }
  }

  expect_failures = [var.logs]
}

run "a_log_key_in_another_region_than_its_entry_is_rejected" {
  command = plan

  variables {
    logs = { kms_key_arns = { "eu-west-2" = "arn:aws:kms:eu-west-1:111122223333:key/22222222-3333-4444-5555-666666666666" } }
  }

  expect_failures = [var.logs]
}

run "a_log_key_on_unmanaged_logs_is_rejected" {
  command = plan

  variables {
    logs = { managed = false, kms_key_arns = { "eu-west-2" = "arn:aws:kms:eu-west-2:111122223333:key/22222222-3333-4444-5555-666666666666" } }
  }

  expect_failures = [var.logs]
}

run "an_unknown_severity_topic_is_rejected" {
  command = plan

  variables {
    alarm_topic_arns = { urgent = "arn:aws:sns:eu-west-2:111122223333:urgent" }
  }

  expect_failures = [var.alarm_topic_arns]
}

run "a_topic_that_is_not_sns_is_rejected" {
  command = plan

  variables {
    alarm_topic_arns = { high = "arn:aws:sqs:eu-west-2:111122223333:signals" }
  }

  expect_failures = [var.alarm_topic_arns]
}

run "more_datapoints_than_periods_is_rejected" {
  command = plan

  variables {
    alarm_evaluation = { evaluation_periods = 1, datapoints_to_alarm = 2 }
  }

  expect_failures = [var.alarm_evaluation]
}

run "a_period_that_is_not_whole_minutes_is_rejected" {
  command = plan

  variables {
    alarm_evaluation = { period_seconds = 90 }
  }

  expect_failures = [var.alarm_evaluation]
}

run "a_boundary_that_is_not_a_policy_is_rejected" {
  command = plan

  variables {
    role_permissions_boundary_arn = "arn:aws:iam::111122223333:role/boundary"
  }

  expect_failures = [var.role_permissions_boundary_arn]
}

run "an_unknown_acknowledged_check_is_rejected" {
  command = plan

  variables {
    acknowledged_checks = ["no_such_check"]
  }

  expect_failures = [var.acknowledged_checks]
}

# Preconditions

run "an_alarm_severity_without_a_topic_is_refused" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], alarm_severity = "critical" } }
  }

  expect_failures = [aws_cloudwatch_metric_alarm.success["home"]]
}

run "a_duration_severity_without_a_topic_is_refused" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], duration_alarm_ms = 5000, duration_alarm_severity = "info" } }
  }

  expect_failures = [aws_cloudwatch_metric_alarm.duration["home"]]
}

run "a_canary_region_without_a_log_key_is_refused" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], region = "us-east-1" } }
    logs     = { kms_key_arns = { "eu-west-2" = "arn:aws:kms:eu-west-2:111122223333:key/22222222-3333-4444-5555-666666666666" } }
  }

  expect_failures = [aws_cloudwatch_log_group.canary["home"]]
}

run "more_than_ten_canaries_in_a_group_is_refused" {
  command = plan

  variables {
    canaries = { for i in range(11) : "c${i}" => { kind = "heartbeat", urls = ["https://www.example.com/"] } }
  }

  expect_failures = [aws_synthetics_group.this[0]]
}

run "eleven_canaries_without_a_group_plan" {
  command = plan

  variables {
    canaries = { for i in range(11) : "c${i}" => { kind = "heartbeat", urls = ["https://www.example.com/"] } }
    group    = false
  }

  assert {
    condition     = length(aws_synthetics_canary.this) == 11 && length(aws_synthetics_group.this) == 0
    error_message = "The group limit applies only to the group."
  }
}

# Checks

run "no_alarm_topics_warns" {
  command = plan

  variables {
    alarm_topic_arns = {}
  }

  expect_failures = [check.failures_reach_someone]
}

run "a_canary_without_an_alarm_warns" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], alarm_severity = "" } }
  }

  expect_failures = [check.failures_reach_someone]
}

run "artifacts_without_a_customer_key_warn" {
  command = plan

  variables {
    artifacts = {}
  }

  expect_failures = [check.artifacts_use_a_customer_key]
}

run "unmanaged_logs_warn" {
  command = plan

  variables {
    logs = { managed = false }
  }

  expect_failures = [check.log_retention_is_bounded]
}

run "a_secret_looking_environment_variable_warns" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], environment = { API_TOKEN = "abc" } } }
  }

  expect_failures = [check.no_secrets_in_canary_config]
}

run "an_authorization_header_warns" {
  command = plan

  variables {
    canaries = { api = { kind = "api", requests = { h = { url = "https://api.example.com/", headers = { Authorization = "Bearer abc" } } } } }
  }

  expect_failures = [check.no_secrets_in_canary_config]
}

run "a_secret_arn_in_the_environment_does_not_warn" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], environment = { LOGIN_SECRET_ARN = "arn:aws:secretsmanager:eu-west-2:111122223333:secret:x-AbCdEf" } } }
  }
}

run "a_plain_http_target_warns" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["http://www.example.com/"] } }
  }

  expect_failures = [check.targets_use_https]
}

run "s3_code_without_a_version_warns" {
  command = plan

  variables {
    canaries = { s = { kind = "script", script = { s3_bucket = "b", s3_key = "k.zip", handler = "k.handler" } } }
  }

  expect_failures = [check.script_code_is_versioned]
}

run "a_stopped_canary_warns" {
  command = plan

  variables {
    canaries = { home = { kind = "heartbeat", urls = ["https://www.example.com/"], start = false } }
  }

  expect_failures = [check.canaries_are_started]
}

run "acknowledged_checks_stay_silent_and_are_recorded" {
  command = plan

  variables {
    canaries            = { home = { kind = "heartbeat", urls = ["http://www.example.com/"], start = false, alarm_severity = "" } }
    artifacts           = {}
    logs                = { managed = false }
    acknowledged_checks = ["failures_reach_someone", "artifacts_use_a_customer_key", "log_retention_is_bounded", "targets_use_https", "canaries_are_started"]
  }

  assert {
    condition     = jsonencode(output.governance.acknowledged_checks) == jsonencode(["artifacts_use_a_customer_key", "canaries_are_started", "failures_reach_someone", "log_retention_is_bounded", "targets_use_https"])
    error_message = "Acknowledged checks are listed, sorted, in governance."
  }
}
