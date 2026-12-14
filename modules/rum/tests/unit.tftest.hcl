# Properties of the module, one run each, named for the property. Plan runs
# against a mocked provider: no credentials, no cost, no replacements reported.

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
  mock_resource "aws_cognito_identity_pool" {
    override_during = plan
    defaults = {
      id  = "eu-west-2:11111111-2222-3333-4444-555555555555"
      arn = "arn:aws:cognito-identity:eu-west-2:111122223333:identitypool/eu-west-2:11111111-2222-3333-4444-555555555555"
    }
  }
  mock_resource "aws_iam_role" {
    override_during = plan
    defaults = {
      arn = "arn:aws:iam::111122223333:role/rum-guest-shop"
    }
  }
  mock_resource "aws_rum_app_monitor" {
    override_during = plan
    defaults = {
      app_monitor_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
      arn            = "arn:aws:rum:eu-west-2:111122223333:appmonitor/shop"
      cw_log_group   = "/aws/vendedlogs/RUMService_shop"
    }
  }
  mock_resource "aws_cloudwatch_metric_alarm" {
    override_during = plan
    defaults = {
      arn = "arn:aws:cloudwatch:eu-west-2:111122223333:alarm:rum-shop"
    }
  }
}

# The baseline is fully configured, so no advisory check fires: terraform test
# fails a run on any check it does not expect.
variables {
  name    = "shop"
  domains = ["shop.example.com", "*.shop.example.com"]
  alarm_topic_arns = {
    warning = "arn:aws:sns:eu-west-2:111122223333:signals-warning"
    high    = "arn:aws:sns:eu-west-2:111122223333:signals-high"
  }
  tags = { CostCentre = "cc-1234" }
}

run "the_app_monitor_records_a_tenth_of_sessions_on_the_shell_domains_without_cookies" {
  command = plan

  assert {
    condition = alltrue([
      aws_rum_app_monitor.this[0].region == "eu-west-2",
      jsonencode(aws_rum_app_monitor.this[0].domain_list) == jsonencode(["shop.example.com", "*.shop.example.com"]),
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].session_sample_rate == 0.1,
      toset(aws_rum_app_monitor.this[0].app_monitor_configuration[0].telemetries) == toset(["errors", "performance", "http"]),
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].allow_cookies == false,
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].enable_xray == false,
      aws_rum_app_monitor.this[0].custom_events[0].status == "DISABLED",
      aws_rum_app_monitor.this[0].cw_log_enabled == false,
    ])
    error_message = "Defaults: 10% of sessions, errors/performance/http, no cookies, no X-Ray, no custom events, no log copy, in the provider's Region."
  }
}

run "the_guest_role_may_only_put_events_to_this_app_monitor" {
  command = plan

  assert {
    condition = aws_iam_role_policy.guest[0].policy == jsonencode({
      Version   = "2012-10-17"
      Statement = [{ Sid = "PutRumEvents", Effect = "Allow", Action = "rum:PutRumEvents", Resource = "arn:aws:rum:eu-west-2:111122223333:appmonitor/shop" }]
    })
    error_message = "The guest role's only permission is rum:PutRumEvents on this app monitor's ARN."
  }
}

run "the_guest_role_trusts_only_unauthenticated_identities_of_its_own_pool" {
  command = plan

  assert {
    condition = jsonencode(jsondecode(aws_iam_role.guest[0].assume_role_policy).Statement) == jsonencode([{
      Effect    = "Allow"
      Principal = { Federated = "cognito-identity.amazonaws.com" }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals             = { "cognito-identity.amazonaws.com:aud" = "eu-west-2:11111111-2222-3333-4444-555555555555" }
        "ForAnyValue:StringLike" = { "cognito-identity.amazonaws.com:amr" = "unauthenticated" }
      }
    }])
    error_message = "Trust: Cognito web identities, aud = this pool, amr = unauthenticated."
  }
}

run "the_identity_pool_admits_guests_on_the_enhanced_flow_only" {
  command = plan

  assert {
    condition = alltrue([
      aws_cognito_identity_pool.this[0].allow_unauthenticated_identities == true,
      aws_cognito_identity_pool.this[0].allow_classic_flow == false,
      aws_cognito_identity_pool.this[0].region == "eu-west-2",
      jsonencode(aws_cognito_identity_pool_roles_attachment.this[0].roles) == jsonencode({ unauthenticated = "arn:aws:iam::111122223333:role/rum-guest-shop" }),
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].identity_pool_id == "eu-west-2:11111111-2222-3333-4444-555555555555",
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].guest_role_arn == null,
    ])
    error_message = "Guests allowed, basic flow off, the guest role as the unauthenticated role, the pool on the app monitor without a guest role (which would switch clients to the basic flow)."
  }
}

run "the_web_client_config_matches_the_app_monitor" {
  command = plan

  assert {
    condition = jsonencode(output.web_client_config.config) == jsonencode({
      endpoint          = "https://dataplane.rum.eu-west-2.amazonaws.com"
      identityPoolId    = "eu-west-2:11111111-2222-3333-4444-555555555555"
      sessionSampleRate = 0.1
      telemetries       = ["errors", "performance", "http"]
      allowCookies      = false
      enableXRay        = false
      recordResourceUrl = false
    })
    error_message = "The client config carries the app monitor's sample rate and telemetries, the Region's data plane, the pool, and no guestRoleArn."
  }

  assert {
    condition = alltrue([
      output.web_client_config.application_id == "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
      output.web_client_config.region == "eu-west-2",
      output.web_client_config.script_url == null,
    ])
    error_message = "application_id is the app monitor ID; npm delivery has no script URL."
  }
}

run "csp_connect_src_lists_exactly_the_data_plane_and_cognito_identity" {
  command = plan

  assert {
    condition     = jsonencode(output.csp_sources) == jsonencode({ connect_src = ["https://dataplane.rum.eu-west-2.amazonaws.com", "https://cognito-identity.eu-west-2.amazonaws.com"], script_src = [] })
    error_message = "Enhanced flow: the data plane and Cognito Identity, no STS; npm delivery: no script source."
  }

  assert {
    condition     = output.web_client_snippet == null
    error_message = "npm delivery emits no snippet."
  }
}

run "the_cdn_snippet_hash_is_in_script_src" {
  command = plan

  variables {
    web_client = { delivery = "cdn", version = "3.2.1", application_version = "2026.12.1" }
  }

  assert {
    condition = alltrue([
      jsonencode(output.csp_sources.script_src) == jsonencode(["https://client.rum.us-east-1.amazonaws.com", "'sha256-${base64sha256(output.web_client_snippet)}'"]),
      strcontains(output.web_client_snippet, "'cwr','aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee','2026.12.1','eu-west-2','https://client.rum.us-east-1.amazonaws.com/3.2.1/cwr.js',"),
      strcontains(output.web_client_snippet, "\"identityPoolId\":\"eu-west-2:11111111-2222-3333-4444-555555555555\""),
      output.web_client_config.script_url == "https://client.rum.us-east-1.amazonaws.com/3.2.1/cwr.js",
    ])
    error_message = "The snippet loads the pinned CDN version with the app monitor's ID, Region and config, and script_src carries the CDN origin and the snippet's own hash."
  }
}

run "a_self_hosted_client_on_the_site_is_allowed_as_self" {
  command = plan

  variables {
    web_client = { delivery = "self_hosted", url = "/assets/cwr.js" }
  }

  assert {
    condition = alltrue([
      output.csp_sources.script_src[0] == "'self'",
      strcontains(output.web_client_snippet, "'/assets/cwr.js'"),
    ])
    error_message = "A path on the site needs 'self' and the snippet's hash."
  }
}

run "a_self_hosted_client_on_another_origin_names_that_origin" {
  command = plan

  variables {
    web_client = { delivery = "self_hosted", url = "https://static.example.com/rum/cwr.js" }
  }

  assert {
    condition     = output.csp_sources.script_src[0] == "https://static.example.com"
    error_message = "An absolute URL contributes its origin to script-src."
  }
}

run "an_existing_pool_is_used_and_nothing_is_created_for_it" {
  command = plan

  variables {
    authorization = { mode = "existing_identity_pool", identity_pool_id = "eu-west-2:99999999-8888-7777-6666-555555555555" }
  }

  assert {
    condition = alltrue([
      length(aws_cognito_identity_pool.this) == 0,
      length(aws_iam_role.guest) == 0,
      length(aws_cognito_identity_pool_roles_attachment.this) == 0,
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].identity_pool_id == "eu-west-2:99999999-8888-7777-6666-555555555555",
      output.identity_pool == null,
      output.web_client_config.config.identityPoolId == "eu-west-2:99999999-8888-7777-6666-555555555555",
      !contains(keys(output.web_client_config.config), "guestRoleArn"),
      jsonencode(output.csp_sources.connect_src) == jsonencode(["https://dataplane.rum.eu-west-2.amazonaws.com", "https://cognito-identity.eu-west-2.amazonaws.com"]),
    ])
    error_message = "existing_identity_pool: no pool or role created, the caller's pool on the app monitor and in the client config, enhanced flow."
  }
}

run "an_existing_pool_on_the_basic_flow_adds_sts_and_the_guest_role" {
  command = plan

  variables {
    authorization = {
      mode             = "existing_identity_pool"
      identity_pool_id = "eu-west-2:99999999-8888-7777-6666-555555555555"
      guest_role_arn   = "arn:aws:iam::111122223333:role/existing-rum-guest"
    }
  }

  assert {
    condition = alltrue([
      output.web_client_config.config.guestRoleArn == "arn:aws:iam::111122223333:role/existing-rum-guest",
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].guest_role_arn == "arn:aws:iam::111122223333:role/existing-rum-guest",
      contains(output.csp_sources.connect_src, "https://sts.eu-west-2.amazonaws.com"),
      output.governance.auth_flow == "cognito_basic",
    ])
    error_message = "With guestRoleArn the web client calls STS itself, so STS joins connect-src."
  }
}

run "application_credentials_need_only_the_data_plane" {
  command = plan

  variables {
    authorization = { mode = "app_credentials" }
  }

  assert {
    condition = alltrue([
      length(aws_cognito_identity_pool.this) == 0,
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].identity_pool_id == null,
      jsonencode(output.csp_sources.connect_src) == jsonencode(["https://dataplane.rum.eu-west-2.amazonaws.com"]),
      !contains(keys(output.web_client_config.config), "identityPoolId"),
      jsondecode(output.put_events_policy).Statement[0].Resource == "arn:aws:rum:eu-west-2:111122223333:appmonitor/shop",
    ])
    error_message = "app_credentials: no pool, the data plane only, and the policy the caller's role needs."
  }
}

run "an_explicit_region_moves_the_monitor_pool_alarms_and_endpoints" {
  command = plan

  variables {
    region = "eu-west-1"
    alarm_topic_arns = {
      warning = "arn:aws:sns:eu-west-1:111122223333:signals-warning"
      high    = "arn:aws:sns:eu-west-1:111122223333:signals-high"
    }
  }

  assert {
    condition = alltrue([
      aws_rum_app_monitor.this[0].region == "eu-west-1",
      aws_cognito_identity_pool.this[0].region == "eu-west-1",
      alltrue([for a in values(aws_cloudwatch_metric_alarm.this) : a.region == "eu-west-1"]),
      output.web_client_config.endpoint == "https://dataplane.rum.eu-west-1.amazonaws.com",
      output.app_monitor.arn == "arn:aws:rum:eu-west-1:111122223333:appmonitor/shop",
    ])
    error_message = "region places the app monitor, its pool and its alarms, and the endpoints follow."
  }
}

run "default_alarms_notify_the_topic_of_their_severity" {
  command = plan

  assert {
    condition     = jsonencode(keys(aws_cloudwatch_metric_alarm.this)) == jsonencode(["http_5xx_per_page_view", "js_errors_per_page_view", "lcp_p75_ms"])
    error_message = "Three alarms are on by default; INP, navigation and min_sessions are off."
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].alarm_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-warning"]),
      aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].ok_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-warning"]),
      aws_cloudwatch_metric_alarm.this["http_5xx_per_page_view"].alarm_actions == toset(["arn:aws:sns:eu-west-2:111122223333:signals-high"]),
      aws_cloudwatch_metric_alarm.this["http_5xx_per_page_view"].tags["Severity"] == "high",
      output.alarms["lcp_p75_ms"].severity == "warning",
    ])
    error_message = "Each alarm notifies, on alarm and recovery, the topic of its severity, and carries the severity as a tag."
  }
}

run "error_rate_alarms_divide_by_page_views_of_this_app_monitor" {
  command = plan

  assert {
    condition = alltrue([
      one([for q in aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].metric_query : q.expression if q.id == "e1"]) == "m1 / m2",
      one([for q in aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].metric_query : q.metric[0].metric_name if q.id == "m1"]) == "JsErrorCount",
      one([for q in aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].metric_query : q.metric[0].metric_name if q.id == "m2"]) == "PageViewCount",
      one([for q in aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].metric_query : jsonencode(q.metric[0].dimensions) if q.id == "m2"]) == jsonencode({ application_name = "shop" }),
      one([for q in aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].metric_query : q.return_data if q.id == "e1"]) == true,
      aws_cloudwatch_metric_alarm.this["js_errors_per_page_view"].threshold == 0.1,
    ])
    error_message = "JsErrorCount / PageViewCount on application_name = the app monitor, so the threshold does not move with traffic."
  }
}

run "percentile_alarms_read_one_metric" {
  command = plan

  assert {
    condition = alltrue([
      length(aws_cloudwatch_metric_alarm.this["lcp_p75_ms"].metric_query) == 1,
      one([for q in aws_cloudwatch_metric_alarm.this["lcp_p75_ms"].metric_query : q.metric[0].stat]) == "p75",
      one([for q in aws_cloudwatch_metric_alarm.this["lcp_p75_ms"].metric_query : q.metric[0].metric_name]) == "WebVitalsLargestContentfulPaint",
      aws_cloudwatch_metric_alarm.this["lcp_p75_ms"].threshold == 2500,
      aws_cloudwatch_metric_alarm.this["lcp_p75_ms"].treat_missing_data == "notBreaching",
    ])
    error_message = "LCP p75 over 2500 ms; no traffic is not an alarm."
  }
}

run "a_silent_web_client_trips_min_sessions" {
  command = plan

  variables {
    alarms = { min_sessions = { threshold = 5, severity = "high" } }
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_metric_alarm.this["min_sessions"].comparison_operator == "LessThanThreshold",
      aws_cloudwatch_metric_alarm.this["min_sessions"].treat_missing_data == "breaching",
      one([for q in aws_cloudwatch_metric_alarm.this["min_sessions"].metric_query : q.metric[0].metric_name]) == "SessionCount",
    ])
    error_message = "min_sessions alarms on too few sessions and on no data at all."
  }
}

run "no_topics_means_no_alarms" {
  command = plan

  variables {
    alarm_topic_arns    = {}
    acknowledged_checks = ["alarms_notify_someone"]
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.this) == 0 ? length(output.alarms) == 0 : false
    error_message = "Without alarm_topic_arns no alarm exists."
  }
}

run "extended_metrics_get_a_destination_and_one_definition_per_metric_and_page" {
  command = plan

  variables {
    extended_metrics = { page_ids = ["/catalog", "/checkout"] }
  }

  assert {
    condition = alltrue([
      aws_rum_metrics_destination.cloudwatch[0].destination == "CloudWatch",
      aws_rum_metrics_destination.cloudwatch[0].region == "eu-west-2",
      length(output.extended_metric_definitions.definitions) == 8,
      output.governance.extended_metrics == 8,
    ])
    error_message = "Four default metrics times two pages: eight definitions, sent to CloudWatch."
  }

  assert {
    condition = alltrue([
      contains([for d in output.extended_metric_definitions.definitions : d.EventPattern if d.Name == "WebVitalsLargestContentfulPaint"], jsonencode({ event_type = ["com.amazon.rum.largest_contentful_paint_event"], metadata = { pageId = ["/checkout"] } })),
      alltrue([for d in output.extended_metric_definitions.definitions : d.ValueKey == "event_details.value" if d.Name == "WebVitalsLargestContentfulPaint"]),
      alltrue([for d in output.extended_metric_definitions.definitions : !contains(keys(d), "ValueKey") if d.Name == "JsErrorCount"]),
      alltrue([for d in output.extended_metric_definitions.definitions : jsonencode(d.DimensionKeys) == jsonencode({ "metadata.pageId" = "PageId" })]),
      contains([for d in output.extended_metric_definitions.definitions : d.EventPattern if d.Name == "Http5xxCount"], jsonencode({ event_details = { response = { status = [{ numeric = [">=", 500, "<=", 599] }] } }, event_type = ["com.amazon.rum.http_event"], metadata = { pageId = ["/catalog"] } })),
    ])
    error_message = "Each definition has the event pattern and value key RUM requires for its metric, filtered and dimensioned by page ID."
  }
}

run "no_page_ids_means_no_destination" {
  command = plan

  assert {
    condition     = length(aws_rum_metrics_destination.cloudwatch) == 0 && output.extended_metric_definitions == null
    error_message = "Without page_ids there is no metrics destination and nothing to define."
  }
}

run "page_filters_reach_the_app_monitor" {
  command = plan

  variables {
    pages = { favorite = ["/checkout"], included = ["https://shop.example.com/checkout"] }
  }

  assert {
    condition = alltrue([
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].favorite_pages == toset(["/checkout"]),
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].included_pages == toset(["https://shop.example.com/checkout"]),
      aws_rum_app_monitor.this[0].app_monitor_configuration[0].excluded_pages == null,
      output.governance.page_filter == "included_only",
    ])
    error_message = "Favourites and included pages are set; excluded pages are left unset, as RUM requires."
  }
}

run "the_guest_role_takes_the_estate_path_and_boundary" {
  command = plan

  variables {
    guest_role = { path = "/rum/", permissions_boundary_arn = "arn:aws:iam::111122223333:policy/estate-boundary" }
  }

  assert {
    condition = alltrue([
      aws_iam_role.guest[0].path == "/rum/",
      aws_iam_role.guest[0].permissions_boundary == "arn:aws:iam::111122223333:policy/estate-boundary",
      one([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : jsonencode(s.Condition) if s.Sid == "GuestRole"]) == jsonencode({ StringEquals = { "iam:PermissionsBoundary" = "arn:aws:iam::111122223333:policy/estate-boundary" } }),
      one([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : s.Resource if s.Sid == "PassGuestRoleToCognito"]) == "arn:aws:iam::111122223333:role/rum/rum-guest-shop",
    ])
    error_message = "The role gets the path and boundary; the deployer may create it only with that boundary and pass it only to Cognito."
  }
}

run "the_deployer_may_pass_the_guest_role_only_to_cognito" {
  command = plan

  assert {
    condition = one([for s in jsondecode(output.deployer_requirements.iam_policy).Statement : jsonencode(s) if s.Sid == "PassGuestRoleToCognito"]) == jsonencode({
      Sid       = "PassGuestRoleToCognito"
      Effect    = "Allow"
      Action    = ["iam:PassRole"]
      Resource  = "arn:aws:iam::111122223333:role/rum-guest-shop"
      Condition = { StringEquals = { "iam:PassedToService" = "cognito-identity.amazonaws.com" } }
    })
    error_message = "PassRole is scoped to the guest role and to Cognito Identity."
  }
}

run "an_app_monitor_name_with_a_hash_becomes_valid_pool_and_role_names" {
  command = plan

  variables {
    name = "shop#web"
  }

  assert {
    condition = alltrue([
      aws_cognito_identity_pool.this[0].identity_pool_name == "shop_web",
      aws_iam_role.guest[0].name == "rum-guest-shop_web",
    ])
    error_message = "# is valid in an app monitor name but not in pool or role names."
  }
}

run "tags_carry_the_module_keys_last" {
  command = plan

  variables {
    tags = { CostCentre = "cc-1234", Module = "spoofed", ManagedBy = "hand" }
  }

  assert {
    condition = alltrue([
      jsonencode(aws_rum_app_monitor.this[0].tags) == jsonencode({ CostCentre = "cc-1234", Module = "rum", ManagedBy = "Terraform" }),
      aws_cognito_identity_pool.this[0].tags["Module"] == "rum",
      aws_iam_role.guest[0].tags["Module"] == "rum",
      aws_cloudwatch_metric_alarm.this["lcp_p75_ms"].tags["Module"] == "rum",
    ])
    error_message = "Every billable resource carries the caller's tags with ManagedBy and Module the module's own."
  }
}

run "create_false_plans_nothing_and_outputs_are_null" {
  command = plan

  variables {
    create           = false
    extended_metrics = { page_ids = ["/catalog"] }
    web_client       = { delivery = "cdn" }
  }

  assert {
    condition = alltrue([
      length(aws_rum_app_monitor.this) == 0,
      length(aws_rum_metrics_destination.cloudwatch) == 0,
      length(aws_cognito_identity_pool.this) == 0,
      length(aws_iam_role.guest) == 0,
      length(aws_iam_role_policy.guest) == 0,
      length(aws_cognito_identity_pool_roles_attachment.this) == 0,
      length(aws_cloudwatch_metric_alarm.this) == 0,
    ])
    error_message = "create = false creates nothing."
  }

  assert {
    condition = alltrue([
      output.app_monitor == null, output.identity_pool == null, output.alarms == null,
      output.web_client_config == null, output.web_client_snippet == null, output.csp_sources == null,
      output.put_events_policy == null, output.extended_metric_definitions == null,
      output.deployer_requirements == null, output.governance == null, output.verify_commands == null,
    ])
    error_message = "create = false leaves every output null."
  }
}
