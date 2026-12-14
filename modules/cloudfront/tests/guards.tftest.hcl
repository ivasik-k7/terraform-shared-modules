# Every validation, precondition and check, with the input that trips it.
# Mocked provider: a refusal here proves the plan-time guard, not what CloudFront accepts.

mock_provider "aws" {
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-west-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
}

variables {
  name    = "shop"
  origins = { site = { type = "s3", bucket_name = "shop-frontends" } }
  behaviors = {
    shell   = { path_pattern = "*", target_origin = "site", spa_index = "index.html" }
    catalog = { order = 10, path_pattern = "/catalog/*", target_origin = "site", release_key = "catalog", entry_points = ["remoteEntry.js"] }
  }
  aliases         = ["www.example.com"]
  certificate_arn = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  web_acl_arn     = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/edge/11111111-2222-3333-4444-555555555555"
}

run "the_baseline_plans_without_a_warning" {
  command = plan
}

# Validations

run "a_name_with_a_dot_is_rejected" {
  command = plan

  variables {
    name = "shop.example"
  }

  expect_failures = [var.name]
}

run "an_s3_origin_without_a_bucket_is_rejected" {
  command = plan

  variables {
    origins = { site = { type = "s3", domain_name = "shop-frontends.s3.amazonaws.com" } }
  }

  expect_failures = [var.origins]
}

run "an_origin_path_ending_in_a_slash_is_rejected" {
  command = plan

  variables {
    origins = { site = { type = "s3", bucket_name = "shop-frontends", origin_path = "/shell/" } }
  }

  expect_failures = [var.origins]
}

run "a_vpc_origin_without_its_id_is_rejected" {
  command = plan

  variables {
    origins = { site = { type = "vpc", domain_name = "internal.example.com" } }
  }

  expect_failures = [var.origins]
}

run "a_read_timeout_beyond_the_quota_is_rejected" {
  command = plan

  variables {
    origins = { site = { type = "custom", domain_name = "api.example.com", read_timeout = 180 } }
  }

  expect_failures = [var.origins]
}

run "more_than_30_secret_headers_are_rejected" {
  command = plan

  variables {
    origin_custom_headers = { site = { for i in range(31) : "X-H${i}" => "v" } }
  }

  expect_failures = [var.origin_custom_headers]
}

run "a_missing_default_behavior_is_rejected" {
  command = plan

  variables {
    behaviors = { catalog = { order = 10, path_pattern = "/catalog/*", target_origin = "site" } }
  }

  expect_failures = [var.behaviors]
}

# /catalog/* and catalog/* are the same pattern to CloudFront; the second
# would never match.
run "a_duplicate_path_pattern_is_rejected" {
  command = plan

  variables {
    behaviors = {
      shell = { path_pattern = "*", target_origin = "site" }
      one   = { order = 1, path_pattern = "/catalog/*", target_origin = "site" }
      two   = { order = 2, path_pattern = "catalog/*", target_origin = "site" }
    }
  }

  expect_failures = [var.behaviors]
}

run "a_duplicate_order_is_rejected" {
  command = plan

  variables {
    behaviors = {
      shell = { path_pattern = "*", target_origin = "site" }
      one   = { order = 1, path_pattern = "/a/*", target_origin = "site" }
      two   = { order = 1, path_pattern = "/b/*", target_origin = "site" }
    }
  }

  expect_failures = [var.behaviors]
}

run "a_method_set_cloudfront_does_not_accept_is_rejected" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "site", allowed_methods = ["GET", "POST"] } }
  }

  expect_failures = [var.behaviors]
}

run "an_unknown_cache_policy_name_is_rejected" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "site", cache_policy = "CachingOptimised" } }
  }

  expect_failures = [var.behaviors]
}

run "release_routing_on_a_non_prefix_pattern_is_rejected" {
  command = plan

  variables {
    behaviors = {
      shell = { path_pattern = "*", target_origin = "site" }
      js    = { order = 1, path_pattern = "*.js", target_origin = "site", release_key = "js", entry_points = ["remoteEntry.js"] }
    }
  }

  expect_failures = [var.behaviors]
}

run "entry_points_without_a_release_key_are_rejected" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "site", entry_points = ["remoteEntry.js"] } }
  }

  expect_failures = [var.behaviors]
}

# A key with nothing to route would get a store entry and a pipeline that changes nothing.
run "a_release_key_without_an_index_or_entry_points_is_rejected" {
  command = plan

  variables {
    behaviors = {
      shell   = { path_pattern = "*", target_origin = "site" }
      catalog = { order = 10, path_pattern = "/catalog/*", target_origin = "site", release_key = "catalog" }
    }
  }

  expect_failures = [var.behaviors]
}

run "the_router_and_an_own_viewer_request_function_are_rejected" {
  command = plan

  variables {
    behaviors = { shell = {
      path_pattern          = "*"
      target_origin         = "site"
      spa_index             = "index.html"
      function_associations = { "viewer-request" = "arn:aws:cloudfront::111122223333:function/mine" }
    } }
  }

  expect_failures = [var.behaviors]
}

run "a_traversal_release_version_is_rejected" {
  command = plan

  variables {
    release_versions = { catalog = ".." }
  }

  expect_failures = [var.release_versions]
}

run "a_cors_wildcard_is_rejected" {
  command = plan

  variables {
    cors_allowed_origins = ["*"]
  }

  expect_failures = [var.cors_allowed_origins]
}

run "an_uppercase_alias_is_rejected" {
  command = plan

  variables {
    aliases = ["WWW.example.com"]
  }

  expect_failures = [var.aliases]
}

run "a_certificate_outside_us_east_1_is_rejected" {
  command = plan

  variables {
    certificate_arn = "arn:aws:acm:eu-west-2:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  }

  expect_failures = [var.certificate_arn]
}

run "a_tls_policy_below_1_2_is_rejected" {
  command = plan

  variables {
    minimum_protocol_version = "TLSv1.1_2016"
  }

  expect_failures = [var.minimum_protocol_version]
}

run "a_regional_web_acl_is_rejected" {
  command = plan

  variables {
    web_acl_arn = "arn:aws:wafv2:eu-west-2:111122223333:regional/webacl/edge/11111111-2222-3333-4444-555555555555"
  }

  expect_failures = [var.web_acl_arn]
}

run "a_geo_allow_list_without_countries_is_rejected" {
  command = plan

  variables {
    geo_restriction = { type = "whitelist" }
  }

  expect_failures = [var.geo_restriction]
}

run "a_log_bucket_with_a_dot_is_rejected" {
  command = plan

  variables {
    logging = { destination = "s3", bucket_arn = "arn:aws:s3:::shop.logs" }
  }

  expect_failures = [var.logging]
}

run "parquet_to_cloudwatch_is_rejected" {
  command = plan

  variables {
    logging = { output_format = "parquet" }
  }

  expect_failures = [var.logging]
}

run "a_log_group_key_outside_us_east_1_is_rejected" {
  command = plan

  variables {
    logging = { kms_key_arn = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555" }
  }

  expect_failures = [var.logging]
}

run "more_datapoints_than_periods_are_rejected" {
  command = plan

  variables {
    alarms = { enabled = true, evaluation_periods = 2, datapoints_to_alarm = 3 }
  }

  expect_failures = [var.alarms]
}

run "an_unknown_check_name_is_rejected" {
  command = plan

  variables {
    acknowledged_checks = ["no_such_check"]
  }

  expect_failures = [var.acknowledged_checks]
}

# Preconditions

run "a_behavior_targeting_a_missing_origin_is_refused" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "nowhere" } }
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "an_origin_group_member_that_is_not_an_origin_is_refused" {
  command = plan

  variables {
    origin_groups = { pair = { primary = "site", secondary = "missing" } }
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "a_secret_header_for_a_missing_origin_is_refused" {
  command = plan

  variables {
    origin_custom_headers = { api = { "X-Origin-Verify" = "secret" } }
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "aliases_without_a_certificate_are_refused" {
  command = plan

  variables {
    certificate_arn     = ""
    acknowledged_checks = ["viewer_tls_floor_is_enforced"]
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

# *.example.com covers one level: not the apex, not two levels down.
run "an_alias_the_certificate_does_not_cover_is_refused" {
  command = plan

  variables {
    aliases             = ["www.example.com", "example.com", "a.b.example.com"]
    certificate_domains = ["*.example.com"]
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "an_alias_the_certificate_covers_passes" {
  command = plan

  variables {
    aliases             = ["www.example.com", "example.com", "*.example.com"]
    certificate_domains = ["example.com", "*.example.com"]
  }
}

run "cors_preset_without_origins_is_refused" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "site", response_headers_policy = "security_cors" } }
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "a_seed_for_a_key_no_behavior_reads_is_refused" {
  command = plan

  variables {
    release_versions = { checkout = "v1" }
  }

  expect_failures = [aws_cloudfront_distribution.this]
}

run "a_latency_alarm_without_additional_metrics_is_refused" {
  command = plan

  variables {
    alarms = { enabled = true, origin_latency_p90_ms = 1000 }
  }

  expect_failures = [aws_cloudwatch_metric_alarm.this]
}

# Checks

run "no_waf_warns" {
  command = plan

  variables {
    web_acl_arn = ""
  }

  expect_failures = [check.web_acl_is_attached]
}

run "no_access_logs_warns" {
  command = plan

  variables {
    logging = { destination = "none" }
  }

  expect_failures = [check.access_logging_is_on]
}

run "logs_kept_forever_warn" {
  command = plan

  variables {
    logging = { retention_days = 0 }
  }

  expect_failures = [check.log_retention_is_bounded]
}

run "a_default_behavior_without_security_headers_warns" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "site", response_headers_policy = "" } }
  }

  expect_failures = [check.default_behavior_sets_security_headers]
}

run "the_default_certificate_warns" {
  command = plan

  variables {
    aliases         = []
    certificate_arn = ""
  }

  expect_failures = [check.viewer_tls_floor_is_enforced]
}

run "plain_http_to_viewers_warns" {
  command = plan

  variables {
    behaviors = { shell = { path_pattern = "*", target_origin = "site", viewer_protocol_policy = "allow-all" } }
  }

  expect_failures = [check.viewers_use_https]
}

run "plain_http_to_a_custom_origin_warns" {
  command = plan

  variables {
    origins = {
      site = { type = "s3", bucket_name = "shop-frontends" }
      api  = { type = "custom", domain_name = "api.example.com", protocol_policy = "match-viewer" }
    }
  }

  expect_failures = [check.custom_origins_use_https]
}

run "an_acknowledged_check_is_silent_and_recorded" {
  command = plan

  variables {
    web_acl_arn         = ""
    acknowledged_checks = ["web_acl_is_attached"]
  }

  assert {
    condition     = jsonencode(output.governance.acknowledged_checks) == jsonencode(["web_acl_is_attached"])
    error_message = "an acknowledged check is recorded in governance."
  }
}
