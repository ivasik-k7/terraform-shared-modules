locals {
  create = var.create

  # Module keys last, so a caller's tags cannot override them.
  module_tags = {
    "ManagedBy" = "Terraform"
    "Module"    = "rum"
  }
  common_tags = merge(var.tags, local.module_tags)

  # Placeholders so ARN expressions still evaluate when create = false.
  partition  = coalesce(one(data.aws_partition.current[*].partition), "aws")
  account_id = coalesce(one(data.aws_caller_identity.current[*].account_id), "000000000000")
  region     = var.region != "" ? var.region : coalesce(one(data.aws_region.current[*].region), "us-east-1")

  acknowledged = toset(var.acknowledged_checks)

  # Built, not read from the resource, so policies and contracts are known at plan.
  app_monitor_arn = "arn:${local.partition}:rum:${local.region}:${local.account_id}:appmonitor/${var.name}"

  mode         = var.authorization.mode
  create_pool  = local.create && local.mode == "cognito"
  uses_pool    = local.mode != "app_credentials"
  classic_flow = local.mode == "existing_identity_pool" && var.authorization.guest_role_arn != ""

  # Cognito identity pool names take [\w\s+=,.@-], IAM role names [\w+=,.@-].
  pool_name = substr(replace(var.name, "#", "_"), 0, 128)
  role_name = substr("rum-guest-${replace(var.name, "#", "_")}", 0, 64)

  identity_pool_id = local.mode == "cognito" ? one(aws_cognito_identity_pool.this[*].id) : (local.mode == "existing_identity_pool" ? var.authorization.identity_pool_id : null)
  guest_role_arn   = local.classic_flow ? var.authorization.guest_role_arn : null

  # The web client builds its Cognito and STS hosts on amazonaws.com in every Region.
  # https://github.com/aws-observability/aws-rum-web/blob/main/docs/troubleshooting.md
  dataplane_endpoint = "https://dataplane.rum.${local.region}.amazonaws.com"
  cognito_endpoint   = "https://cognito-identity.${local.region}.amazonaws.com"
  sts_endpoint       = "https://sts.${local.region}.amazonaws.com"
  cdn_origin         = "https://client.rum.us-east-1.amazonaws.com"

  # Keys chosen from known inputs, so the config's shape is known at plan even
  # while the identity pool ID is not.
  client_string_keys = concat(["endpoint"], local.uses_pool ? ["identityPoolId"] : [], local.classic_flow ? ["guestRoleArn"] : [])
  client_strings = { for k, v in {
    endpoint       = local.dataplane_endpoint
    identityPoolId = local.identity_pool_id
    guestRoleArn   = local.guest_role_arn
  } : k => v if contains(local.client_string_keys, k) }

  client_config = merge(local.client_strings, {
    sessionSampleRate = var.session_sample_rate
    telemetries       = var.telemetries
    allowCookies      = var.allow_cookies
    enableXRay        = var.enable_xray
    recordResourceUrl = var.record_resource_urls
  })

  app_monitor_id = one(aws_rum_app_monitor.this[*].app_monitor_id)

  script_url = var.web_client.delivery == "cdn" ? "${local.cdn_origin}/${var.web_client.version}/cwr.js" : var.web_client.url

  # The loader of aws-rum-web's CDN installation, on one line; the CSP hash
  # covers exactly this text. https://github.com/aws-observability/aws-rum-web/blob/main/docs/cdn_installation.md
  snippet = !local.create || var.web_client.delivery == "npm" ? null : format(
    "(function(n,i,v,r,s,c,u,x,z){x=window.AwsRumClient={q:[],n:n,i:i,v:v,r:r,c:c,u:u};window[n]=function(c,p){x.q.push({c:c,p:p});};z=document.createElement('script');z.async=true;z.src=s;document.head.insertBefore(z,document.getElementsByTagName('script')[0]);})('cwr','%s','%s','%s','%s',%s);",
    coalesce(local.app_monitor_id, "00000000-0000-0000-0000-000000000000"),
    var.web_client.application_version,
    local.region,
    local.script_url,
    jsonencode(local.client_config),
  )

  script_origin = var.web_client.delivery == "cdn" ? local.cdn_origin : (startswith(var.web_client.url, "https://") ? regex("^https://[^/]+", var.web_client.url) : "'self'")

  csp_sources = {
    connect_src = concat([local.dataplane_endpoint], local.uses_pool ? [local.cognito_endpoint] : [], local.classic_flow ? [local.sts_endpoint] : [])
    script_src  = var.web_client.delivery == "npm" ? [] : [local.script_origin, "'sha256-${base64sha256(coalesce(local.snippet, "-"))}'"]
  }

  # Event patterns RUM requires for extended metrics of its default metrics.
  # https://docs.aws.amazon.com/cloudwatchrum/latest/APIReference/API_MetricDefinitionRequest.html
  extended_metric_specs = {
    JsErrorCount                    = { value_key = "", pattern = { event_type = ["com.amazon.rum.js_error_event"] } }
    Http4xxCount                    = { value_key = "", pattern = { event_type = ["com.amazon.rum.http_event"], event_details = { response = { status = [{ numeric = [">=", 400, "<", 500] }] } } } }
    Http5xxCount                    = { value_key = "", pattern = { event_type = ["com.amazon.rum.http_event"], event_details = { response = { status = [{ numeric = [">=", 500, "<=", 599] }] } } } }
    PageViewCount                   = { value_key = "", pattern = { event_type = ["com.amazon.rum.page_view_event"] } }
    PerformanceNavigationDuration   = { value_key = "event_details.duration", pattern = { event_type = ["com.amazon.rum.performance_navigation_event"] } }
    WebVitalsLargestContentfulPaint = { value_key = "event_details.value", pattern = { event_type = ["com.amazon.rum.largest_contentful_paint_event"] } }
    WebVitalsCumulativeLayoutShift  = { value_key = "event_details.value", pattern = { event_type = ["com.amazon.rum.cumulative_layout_shift_event"] } }
  }

  extended_metrics_on = local.create && length(var.extended_metrics.page_ids) > 0

  extended_metric_pairs = [for pair in setproduct(var.extended_metrics.metrics, var.extended_metrics.page_ids) : {
    metric  = pair[0]
    page_id = pair[1]
    spec    = local.extended_metric_specs[pair[0]]
  }]

  extended_metric_definitions = concat(
    [for p in local.extended_metric_pairs : {
      Name          = p.metric
      Namespace     = "AWS/RUM"
      ValueKey      = p.spec.value_key
      DimensionKeys = { "metadata.pageId" = "PageId" }
      EventPattern  = jsonencode(merge(p.spec.pattern, { metadata = { pageId = [p.page_id] } }))
    } if p.spec.value_key != ""],
    [for p in local.extended_metric_pairs : {
      Name          = p.metric
      Namespace     = "AWS/RUM"
      DimensionKeys = { "metadata.pageId" = "PageId" }
      EventPattern  = jsonencode(merge(p.spec.pattern, { metadata = { pageId = [p.page_id] } }))
    } if p.spec.value_key == ""],
  )
}

locals {
  put_events_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "PutRumEvents"
      Effect   = "Allow"
      Action   = "rum:PutRumEvents"
      Resource = local.app_monitor_arn
    }]
  })
}

locals {
  # Every RUM metric carries application_name = the app monitor's name.
  # https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-RUM-metrics.html
  alarm_definitions = {
    js_errors_per_page_view = {
      config     = var.alarms.js_errors_per_page_view, metric = "JsErrorCount", statistic = "Sum", per_page_view = true
      comparison = "GreaterThanThreshold", missing = "notBreaching"
      what       = "JavaScript errors per page view above the threshold: a release, or a remote entry, throws in the browser."
    }
    http_5xx_per_page_view = {
      config     = var.alarms.http_5xx_per_page_view, metric = "Http5xxCount", statistic = "Sum", per_page_view = true
      comparison = "GreaterThanThreshold", missing = "notBreaching"
      what       = "Failed (5xx) fetch and XMLHttpRequest calls per page view above the threshold: an API the micro-frontends call is failing for real users."
    }
    lcp_p75_ms = {
      config     = var.alarms.lcp_p75_ms, metric = "WebVitalsLargestContentfulPaint", statistic = "p75", per_page_view = false
      comparison = "GreaterThanThreshold", missing = "notBreaching"
      what       = "Largest Contentful Paint p75 above the threshold (ms): the main content appears late for a quarter of users."
    }
    inp_p75_ms = {
      config     = var.alarms.inp_p75_ms, metric = "WebVitalsInteractionToNextPaint", statistic = "p75", per_page_view = false
      comparison = "GreaterThanThreshold", missing = "notBreaching"
      what       = "Interaction to Next Paint p75 above the threshold (ms): the page reacts slowly to clicks and typing."
    }
    navigation_p90_ms = {
      config     = var.alarms.navigation_p90_ms, metric = "PerformanceNavigationDuration", statistic = "p90", per_page_view = false
      comparison = "GreaterThanThreshold", missing = "notBreaching"
      what       = "Page load p90 above the threshold (ms)."
    }
    min_sessions = {
      config     = var.alarms.min_sessions, metric = "SessionCount", statistic = "Sum", per_page_view = false
      comparison = "LessThanThreshold", missing = "breaching"
      what       = "Fewer sessions than the threshold, or none reported: the web client stopped sending (CSP, credentials, a release that dropped it) or the site is down."
    }
  }

  alarms = !local.create || length(var.alarm_topic_arns) == 0 ? {} : {
    for k, a in local.alarm_definitions : k => a if a.config.threshold > 0
  }
}
