# One run per property. mock_provider reports no replacements and proves nothing about what
# CloudFront accepts; runs that read computed values (ARNs, domain name) use command = apply.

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
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id             = "EDFDVBD6EXAMPLE"
      arn            = "arn:aws:cloudfront::111122223333:distribution/EDFDVBD6EXAMPLE"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }
  mock_resource "aws_cloudfront_key_value_store" {
    defaults = { arn = "arn:aws:cloudfront::111122223333:key-value-store/11111111-2222-3333-4444-555555555555" }
  }
  mock_resource "aws_cloudfront_function" {
    defaults = { arn = "arn:aws:cloudfront::111122223333:function/shop-router" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:111122223333:log-group:/aws/cloudfront/shop" }
  }
  mock_resource "aws_cloudwatch_log_delivery_source" {
    defaults = { arn = "arn:aws:logs:us-east-1:111122223333:delivery-source:shop-access" }
  }
  mock_resource "aws_cloudwatch_log_delivery_destination" {
    defaults = { arn = "arn:aws:logs:us-east-1:111122223333:delivery-destination:shop-access" }
  }
}

# Fully configured, so no advisory check fires: terraform test fails a run on
# any check it does not expect.
variables {
  name = "shop"
  tags = { CostCentre = "cc-1234" }

  origins = {
    frontends = {
      type        = "s3"
      bucket_name = "shop-frontends"
      kms_key_arn = "arn:aws:kms:eu-west-2:111122223333:key/11111111-2222-3333-4444-555555555555"
    }
    shell = { type = "s3", bucket_name = "shop-frontends", origin_path = "/shell" }
    api   = { type = "custom", domain_name = "api.example.com" }
  }

  behaviors = {
    shell = { path_pattern = "*", target_origin = "shell", spa_index = "index.html", release_key = "shell" }
    zebra = { order = 1, path_pattern = "/catalog/*", target_origin = "frontends", release_key = "catalog", entry_points = ["remoteEntry.js"], response_headers_policy = "security_cors" }
    alpha = { order = 2, path_pattern = "/assets/*", target_origin = "frontends", cache_policy = "immutable" }
    api   = { order = 3, path_pattern = "/api/*", target_origin = "api", cache_policy = "CachingDisabled", origin_request_policy = "AllViewerExceptHostHeader" }
  }

  release_versions     = { shell = "v1", catalog = "v1" }
  cors_allowed_origins = ["https://www.example.com"]

  aliases             = ["www.example.com"]
  certificate_arn     = "arn:aws:acm:us-east-1:111122223333:certificate/11111111-2222-3333-4444-555555555555"
  certificate_domains = ["*.example.com"]
  web_acl_arn         = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/edge/11111111-2222-3333-4444-555555555555"
}

run "the_viewer_defaults_are_tls12_sni_http3_ipv6_and_https" {
  command = plan

  assert {
    condition = alltrue([
      aws_cloudfront_distribution.this[0].viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021",
      aws_cloudfront_distribution.this[0].viewer_certificate[0].ssl_support_method == "sni-only",
      aws_cloudfront_distribution.this[0].viewer_certificate[0].cloudfront_default_certificate == false,
      aws_cloudfront_distribution.this[0].http_version == "http2and3",
      aws_cloudfront_distribution.this[0].is_ipv6_enabled == true,
      aws_cloudfront_distribution.this[0].price_class == "PriceClass_100",
      aws_cloudfront_distribution.this[0].default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https",
      aws_cloudfront_distribution.this[0].default_cache_behavior[0].compress == true,
    ])
    error_message = "TLS 1.2 with SNI, HTTP/2 and 3, IPv6, PriceClass_100 and redirect to HTTPS by default."
  }
}

run "module_tags_are_added_last" {
  command = plan

  variables {
    tags = { CostCentre = "cc-1234", Module = "something-else" }
  }

  assert {
    condition     = jsonencode(aws_cloudfront_distribution.this[0].tags) == jsonencode({ CostCentre = "cc-1234", ManagedBy = "Terraform", Module = "cloudfront" })
    error_message = "caller tags are kept, and the module's own keys cannot be overridden."
  }
}

# Keys sort zebra after alpha; precedence must follow order, not the key.
run "behaviors_are_ordered_by_order_not_by_key" {
  command = plan

  assert {
    condition     = jsonencode([for b in aws_cloudfront_distribution.this[0].ordered_cache_behavior : b.path_pattern]) == jsonencode(["/catalog/*", "/assets/*", "/api/*"])
    error_message = "ordered behaviors follow their order field."
  }
}

run "s3_origins_use_the_regional_endpoint_and_a_signing_oac" {
  command = plan

  assert {
    condition = alltrue([
      one([for o in aws_cloudfront_distribution.this[0].origin : o.domain_name if o.origin_id == "frontends"]) == "shop-frontends.s3.eu-west-2.amazonaws.com",
      one([for o in aws_cloudfront_distribution.this[0].origin : o.origin_path if o.origin_id == "shell"]) == "/shell",
      aws_cloudfront_origin_access_control.s3[0].signing_behavior == "always",
      aws_cloudfront_origin_access_control.s3[0].signing_protocol == "sigv4",
      aws_cloudfront_origin_access_control.s3[0].origin_access_control_origin_type == "s3",
    ])
    error_message = "S3 origins use the bucket's regional endpoint, and one OAC signs every request with SigV4."
  }
}

run "custom_origins_speak_tls12_only" {
  command = plan

  assert {
    condition = alltrue([for o in aws_cloudfront_distribution.this[0].origin : length(o.custom_origin_config) == 0 ? true : (
      o.custom_origin_config[0].origin_protocol_policy == "https-only" && jsonencode(o.custom_origin_config[0].origin_ssl_protocols) == jsonencode(["TLSv1.2"])
    )])
    error_message = "custom origins default to https-only with TLS 1.2."
  }
}

run "only_the_presets_a_behavior_names_are_created" {
  command = plan

  assert {
    condition = alltrue([
      jsonencode(sort(keys(aws_cloudfront_cache_policy.preset))) == jsonencode(["immutable", "origin_controlled"]),
      jsonencode(sort(keys(aws_cloudfront_response_headers_policy.preset))) == jsonencode(["security", "security_cors"]),
      aws_cloudfront_cache_policy.preset["immutable"].default_ttl == 31536000,
      aws_cloudfront_cache_policy.preset["origin_controlled"].default_ttl == 0,
    ])
    error_message = "unused presets are not created (custom policies are limited to 20 per account)."
  }
}

run "managed_policy_names_resolve_to_their_aws_ids" {
  command = plan

  assert {
    condition = alltrue([
      output.policy_ids["api"].cache == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad",
      output.policy_ids["api"].origin_request == "b689b0a8-53d0-40ab-baf2-68738e2966ac",
      output.policy_ids["alpha"].origin_request == null,
    ])
    error_message = "CachingDisabled and AllViewerExceptHostHeader resolve to the IDs AWS documents."
  }
}

run "security_headers_override_the_origin" {
  command = plan

  assert {
    condition = alltrue([
      aws_cloudfront_response_headers_policy.preset["security"].security_headers_config[0].strict_transport_security[0].access_control_max_age_sec == 63072000,
      aws_cloudfront_response_headers_policy.preset["security"].security_headers_config[0].strict_transport_security[0].override == true,
      aws_cloudfront_response_headers_policy.preset["security"].security_headers_config[0].frame_options[0].frame_option == "DENY",
      length(aws_cloudfront_response_headers_policy.preset["security"].cors_config) == 0,
      jsonencode(aws_cloudfront_response_headers_policy.preset["security_cors"].cors_config[0].access_control_allow_origins[0].items) == jsonencode(["https://www.example.com"]),
      aws_cloudfront_response_headers_policy.preset["security_cors"].cors_config[0].access_control_allow_credentials == false,
    ])
    error_message = "HSTS two years and DENY by default; CORS only in security_cors, for the listed origins, without credentials."
  }
}

# The trap the router exists for: a distribution-wide 403/404 -> index.html
# rewrite turns a missing JS chunk into HTML with status 200.
run "spa_routing_uses_the_router_not_error_responses" {
  command = plan

  assert {
    condition = alltrue([
      length(aws_cloudfront_distribution.this[0].custom_error_response) == 0,
      aws_cloudfront_function.router[0].runtime == "cloudfront-js-2.0",
      strcontains(aws_cloudfront_function.router[0].code, "\"prefix\":\"/catalog/\""),
      strcontains(aws_cloudfront_function.router[0].code, "cf.kvs()"),
      length(aws_cloudfront_function.router[0].code) <= 10240,
    ])
    error_message = "no custom error responses; one cloudfront-js-2.0 router that knows the routed prefixes."
  }
}

# /index.html has an extension, so the router matches it against entries; without the
# index there, a direct request for it is served from the unversioned path.
run "a_direct_request_for_the_index_is_release_routed" {
  command = plan

  assert {
    condition = alltrue([
      strcontains(aws_cloudfront_function.router[0].code, "{\"entries\":[\"index.html\"],\"index\":\"index.html\",\"key\":\"shell\",\"prefix\":\"/\"}"),
      strcontains(aws_cloudfront_function.router[0].code, "{\"entries\":[\"remoteEntry.js\"],\"index\":\"\",\"key\":\"catalog\",\"prefix\":\"/catalog/\"}"),
    ])
    error_message = "a behavior's spa_index is among its routed entries, ahead of its entry_points."
  }
}

run "only_routed_behaviors_get_the_router" {
  command = apply

  assert {
    condition = alltrue([
      jsonencode([for f in aws_cloudfront_distribution.this[0].default_cache_behavior[0].function_association : f.event_type]) == jsonencode(["viewer-request"]),
      jsonencode([for b in aws_cloudfront_distribution.this[0].ordered_cache_behavior : length(b.function_association)]) == jsonencode([1, 0, 0]),
    ])
    error_message = "the shell and catalog behaviors run the router on viewer request; assets and api run nothing."
  }
}

run "release_keys_are_seeded_once_and_owned_by_ci" {
  command = plan

  assert {
    condition = alltrue([
      length(aws_cloudfront_key_value_store.this) == 1,
      jsonencode(sort(keys(aws_cloudfrontkeyvaluestore_key.release))) == jsonencode(["catalog", "shell"]),
      aws_cloudfrontkeyvaluestore_key.release["catalog"].value == "v1",
    ])
    error_message = "one store, one seed per release key."
  }
  # ignore_changes = [value] is what stops an apply from rolling back a
  # release CI made; a plan cannot show that, so routing.tf is the evidence.
}

run "without_routing_there_is_no_function_and_no_store" {
  command = plan

  variables {
    behaviors = {
      site = { path_pattern = "*", target_origin = "frontends" }
    }
    release_versions = {}
  }

  assert {
    condition = alltrue([
      length(aws_cloudfront_function.router) == 0,
      length(aws_cloudfront_key_value_store.this) == 0,
      length(aws_cloudfront_distribution.this[0].default_cache_behavior[0].function_association) == 0,
      output.key_value_store == null,
    ])
    error_message = "no routed behavior: no router, no store."
  }
}

run "a_pipeline_may_write_only_its_own_prefix" {
  command = apply

  assert {
    condition = alltrue([
      jsondecode(output.deployment_policy["zebra"].iam_policy).Statement[0].Resource == "arn:aws:s3:::shop-frontends/catalog/*",
      jsondecode(output.deployment_policy["zebra"].iam_policy).Statement[1].Condition.StringLike["s3:prefix"][0] == "catalog/*",
      jsondecode(output.deployment_policy["zebra"].iam_policy).Statement[2].Resource == "arn:aws:cloudfront::111122223333:distribution/EDFDVBD6EXAMPLE",
      jsondecode(output.deployment_policy["zebra"].iam_policy).Statement[3].Resource == "arn:aws:cloudfront::111122223333:key-value-store/11111111-2222-3333-4444-555555555555",
      jsondecode(output.deployment_policy["zebra"].iam_policy).Statement[4].Condition.StringEquals["kms:ViaService"] == "s3.eu-west-2.amazonaws.com",
      output.deployment_policy["shell"].prefix == "shell/",
      output.deployment_policy["zebra"].path == "/catalog/*",
      !contains(keys(output.deployment_policy), "api"),
    ])
    error_message = "catalog writes catalog/ only, the shell writes shell/ only, and the api (not S3) gets no deployment policy."
  }
}

run "the_bucket_statement_names_this_distribution_and_its_paths" {
  command = apply

  assert {
    condition = alltrue([
      length(output.origin_bucket_policy_requirements) == 1,
      output.origin_bucket_policy_requirements["shop-frontends"].statement.Condition.StringEquals["AWS:SourceArn"] == "arn:aws:cloudfront::111122223333:distribution/EDFDVBD6EXAMPLE",
      jsonencode(sort(output.origin_bucket_policy_requirements["shop-frontends"].statement.Resource)) == jsonencode(["arn:aws:s3:::shop-frontends/*", "arn:aws:s3:::shop-frontends/shell/*"]),
    ])
    error_message = "one statement per bucket, for this distribution, on the origin paths."
  }
}

run "the_key_contract_has_one_entry_per_key" {
  command = apply

  assert {
    condition = alltrue([
      length(output.kms_key_policy_requirements) == 1,
      output.kms_key_policy_requirements[0].sid == "CloudFrontOriginRead",
      jsonencode(output.kms_key_policy_requirements[0].principals.services) == jsonencode(["cloudfront.amazonaws.com"]),
      jsonencode(output.kms_key_policy_requirements[0].conditions[0].values) == jsonencode(["arn:aws:cloudfront::111122223333:distribution/EDFDVBD6EXAMPLE"]),
    ])
    error_message = "CloudFront may use the origin key for this distribution only, in one contract v2 entry."
  }
}

run "alias_records_cover_both_address_families" {
  command = apply

  assert {
    condition = alltrue([
      jsonencode(sort(keys(output.alias_records))) == jsonencode(["www.example.com/A", "www.example.com/AAAA"]),
      output.alias_records["www.example.com/AAAA"].alias.zone_id == "Z2FDTNDATAQYW2",
      output.alias_records["www.example.com/A"].alias.evaluate_target_health == false,
    ])
    error_message = "with IPv6 on, each alias gets an A and an AAAA alias record."
  }
}

run "without_ipv6_only_a_records" {
  command = apply

  variables {
    ipv6_enabled = false
  }

  assert {
    condition     = jsonencode(keys(output.alias_records)) == jsonencode(["www.example.com/A"])
    error_message = "with IPv6 off, no AAAA record."
  }
}

run "access_logs_go_to_us_east_1_with_bounded_retention" {
  command = plan

  assert {
    condition = alltrue([
      aws_cloudwatch_log_group.access[0].region == "us-east-1",
      aws_cloudwatch_log_group.access[0].name == "cloudfront-shop",
      aws_cloudwatch_log_group.access[0].retention_in_days == 30,
      aws_cloudwatch_log_delivery_source.access[0].region == "us-east-1",
      aws_cloudwatch_log_delivery_source.access[0].log_type == "ACCESS_LOGS",
      aws_cloudwatch_log_delivery_destination.access[0].delivery_destination_configuration[0].destination_resource_arn == "arn:aws:logs:us-east-1:111122223333:log-group:cloudfront-shop",
    ])
    error_message = "the default is standard logging v2 to a 30-day log group, all in us-east-1."
  }
}

run "s3_logging_emits_the_bucket_statement" {
  command = plan

  variables {
    logging = { destination = "s3", bucket_arn = "arn:aws:s3:::shop-logs", prefix = "cloudfront" }
  }

  assert {
    condition = alltrue([
      length(aws_cloudwatch_log_group.access) == 0,
      output.log_bucket_policy_requirements.statement.Resource == "arn:aws:s3:::shop-logs/cloudfront/*",
      output.log_bucket_policy_requirements.statement.Condition.ArnLike["aws:SourceArn"] == "arn:aws:logs:us-east-1:111122223333:delivery-source:shop-access",
      aws_cloudwatch_log_delivery_destination.access[0].delivery_destination_configuration[0].destination_resource_arn == "arn:aws:s3:::shop-logs/cloudfront",
    ])
    error_message = "logs to S3 write under the prefix, and the bucket statement admits only this delivery source."
  }
}

run "alarms_watch_the_global_metrics_in_us_east_1" {
  command = plan

  variables {
    additional_metrics = true
    alarms             = { enabled = true, actions = ["arn:aws:sns:us-east-1:111122223333:edge"], origin_latency_p90_ms = 1000 }
  }

  assert {
    condition = alltrue([
      jsonencode(sort(keys(aws_cloudwatch_metric_alarm.this))) == jsonencode(["4xx-error-rate", "5xx-error-rate", "origin-latency-p90"]),
      aws_cloudwatch_metric_alarm.this["5xx-error-rate"].region == "us-east-1",
      aws_cloudwatch_metric_alarm.this["5xx-error-rate"].namespace == "AWS/CloudFront",
      aws_cloudwatch_metric_alarm.this["5xx-error-rate"].dimensions["Region"] == "Global",
      aws_cloudwatch_metric_alarm.this["origin-latency-p90"].extended_statistic == "p90",
      length(aws_cloudfront_monitoring_subscription.this) == 1,
    ])
    error_message = "alarms on AWS/CloudFront with Region = Global, in us-east-1; the latency alarm on p90 with the subscription."
  }
}

run "create_false_plans_nothing_and_outputs_null" {
  command = plan

  variables {
    create = false
  }

  assert {
    condition = alltrue([
      length(aws_cloudfront_distribution.this) == 0,
      length(aws_cloudfront_origin_access_control.s3) == 0,
      length(aws_cloudfront_cache_policy.preset) == 0,
      length(aws_cloudfront_response_headers_policy.preset) == 0,
      length(aws_cloudfront_function.router) == 0,
      length(aws_cloudfront_key_value_store.this) == 0,
      length(aws_cloudfrontkeyvaluestore_key.release) == 0,
      length(aws_cloudwatch_log_group.access) == 0,
      length(aws_cloudwatch_log_delivery.access) == 0,
      length(aws_cloudwatch_metric_alarm.this) == 0,
    ])
    error_message = "create = false plans no resource."
  }

  assert {
    condition = alltrue([
      output.distribution == null, output.alias_records == null, output.key_value_store == null,
      output.router_function_arn == null, output.policy_ids == null, output.access_log_group_name == null,
      output.deployment_policy == null, output.origin_bucket_policy_requirements == null,
      output.log_bucket_policy_requirements == null, output.kms_key_policy_requirements == null,
      output.deployer_requirements == null, output.governance == null, output.verify_commands == null,
    ])
    error_message = "create = false leaves every output null."
  }
}
